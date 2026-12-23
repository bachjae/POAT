"""The app's vision path in Python: MoveNet on a crop that follows the player,
and the EfficientDet-Lite0 racquet detector. Same models, same maths as
lib/core/pose/ (player_tracker.dart, racquet_decoder.dart).

Dev only. Needs: numpy opencv-python-headless ai-edge-litert
"""
import math
import os

import cv2
import numpy as np
from ai_edge_litert.interpreter import Interpreter

MODELS = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                      "..", "..", "assets", "models")
RACQUET_CLASS = 42


def _crop(rgb, box, size, interpolation):
    x0, y0, side = box
    k = size / side
    m = np.float32([[k, 0, -x0 * k], [0, k, -y0 * k]])
    return cv2.warpAffine(rgb, m, (size, size), flags=interpolation)


class Pose:
    def __init__(self, name="movenet_thunder", size=256):
        self.size = size
        self.net = Interpreter(os.path.join(MODELS, name + ".tflite"), num_threads=2)
        self.net.allocate_tensors()
        self.inp = self.net.get_input_details()[0]["index"]
        self.out = self.net.get_output_details()[0]["index"]

    def crop(self, rgb, box):
        """box = (x0, y0, side) in source pixels -> 17x3 (x, y, score)."""
        x0, y0, side = box
        im = _crop(rgb, box, self.size,
                   cv2.INTER_NEAREST if self.size / side > .5 else cv2.INTER_LINEAR)
        self.net.set_tensor(self.inp, im[None].astype(np.uint8))
        self.net.invoke()
        r = self.net.get_tensor(self.out)[0, 0]
        return np.stack([r[:, 1] * side + x0, r[:, 0] * side + y0, r[:, 2]], 1)

    def full(self, rgb):
        h, w = rgb.shape[:2]
        side = max(w, h)
        return self.crop(rgb, ((w - side) / 2, (h - side) / 2, side))


def next_crop(kp, w, h):
    """Square round the hips sized to the body; None if the trunk is not seen."""
    seen = kp[:, 2] > .2
    if not (seen[[5, 6]].any() and seen[[11, 12]].any()):
        return None
    hip = np.mean([kp[i, :2] for i in (11, 12) if seen[i]], axis=0)
    reach = np.abs(kp[:, :2] - hip).max(1)
    trunk = max(reach[i] for i in (5, 6, 11, 12) if seen[i])
    half = max(24, min(max(trunk * 1.9, reach[seen].max() * 1.25), max(w, h) / 2))
    return hip[0] - half, hip[1] - half, 2 * half


def _anchors(size, scale=3.0):
    out = []
    for level in range(3, 8):
        stride = 2 ** level
        cells = math.ceil(size / stride)
        for y in range(cells):
            for x in range(cells):
                for octave in range(3):
                    for aspect in (1.0, 2.0, 0.5):
                        base = scale * stride * 2 ** (octave / 3)
                        q = math.sqrt(aspect)
                        out.append(((y + .5) * stride, (x + .5) * stride,
                                    base / q, base * q))
    return np.array(out, np.float32)


class Det:
    def __init__(self, size=320):
        self.size = size
        self.anchors = _anchors(size)
        self.net = Interpreter(
            os.path.join(MODELS, "racquet_efficientdet_lite0.tflite"), num_threads=2)
        self.net.allocate_tensors()
        self.inp = self.net.get_input_details()[0]["index"]
        for d in self.net.get_output_details():
            if d["shape"][-1] == 4:
                self.boxes = d["index"]
            else:
                self.scores = d["index"]

    def best(self, rgb, box):
        """Highest scoring racquet as (x0, y0, x1, y1, score) in source pixels."""
        x0, y0, side = box
        im = _crop(rgb, box, self.size, cv2.INTER_LINEAR)
        self.net.set_tensor(self.inp, im[None].astype(np.uint8))
        self.net.invoke()
        scores = self.net.get_tensor(self.scores)[0][:, RACQUET_CLASS]
        i = int(scores.argmax())
        ty, tx, th, tw = self.net.get_tensor(self.boxes)[0][i]
        ay, ax, ah, aw = self.anchors[i]
        k = self.size / side
        cy, cx = ty * ah + ay, tx * aw + ax
        h, w = math.exp(min(th, 5)) * ah, math.exp(min(tw, 5)) * aw
        return ((cx - w / 2) / k + x0, (cy - h / 2) / k + y0,
                (cx + w / 2) / k + x0, (cy + h / 2) / k + y0, float(scores[i]))


def iou(a, b):
    w = min(a[2], b[2]) - max(a[0], b[0])
    h = min(a[3], b[3]) - max(a[1], b[1])
    if w <= 0 or h <= 0:
        return 0.0
    i = w * h
    return i / ((a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - i)
