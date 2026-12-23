"""How well does the app find the player's arms and racquet?

Scores the bundled models on every COCO val2017 photo that has both a labelled
racquet and a fully labelled player. Each player is scaled to 45% of the height
of a 1280x720 frame, about what a phone beside the court sees.

    python3 coco_eval.py /path/to/coco

The folder needs annotations/instances_val2017.json,
annotations/person_keypoints_val2017.json and img/<photo>.jpg. Photos that are
missing are listed as links to download. Dev only, nothing here ships.
"""
import json
import math
import os
import sys

import cv2
import numpy as np

from pipe import Det, Pose, iou, next_crop

W, H = 1280, 720
ARMS = (7, 8, 9, 10)


def load(root):
    ann = os.path.join(root, "annotations")
    with open(os.path.join(ann, "instances_val2017.json")) as f:
        inst = json.load(f)
    with open(os.path.join(ann, "person_keypoints_val2017.json")) as f:
        people = json.load(f)
    names = {i["id"]: i["file_name"] for i in inst["images"]}
    rackets, players = {}, {}
    for a in inst["annotations"]:
        if a["category_id"] == 43 and not a["iscrowd"]:
            rackets.setdefault(a["image_id"], []).append(a["bbox"])
    for a in people["annotations"]:
        if not a["iscrowd"] and a["num_keypoints"] >= 12:
            players.setdefault(a["image_id"], []).append(a)
    return [(names[i], rackets[i], max(players[i], key=lambda a: a["area"]))
            for i in rackets if i in players]


def gap(box, p):
    """Distance from a point to a box."""
    return math.hypot(max(box[0] - p[0], 0, p[0] - box[2]),
                      max(box[1] - p[1], 0, p[1] - box[3]))


def direction(a, b):
    return math.degrees(math.atan2(b[0] - a[0], a[1] - b[1]))


def off(a, b):
    return abs((a - b + 180) % 360 - 180)


def main(root):
    photos = load(root)
    missing = [n for n, _, _ in photos
               if not os.path.exists(os.path.join(root, "img", n))]
    if missing:
        print("\n".join("https://s3.amazonaws.com/images.cocodataset.org/val2017/" + n
                        for n in missing))
        sys.exit(f"{len(missing)} photos missing from {root}/img (links above)")

    pose, det = Pose(), Det()
    hits = {"whole frame": [], "tracked crop": []}
    racquets, seen_err, guess_err = 0, [], []
    for name, rackets, player in photos:
        truth = np.array(player["keypoints"], float).reshape(17, 3)
        if not all(truth[j, 2] > 0 for j in (5, 6, 11, 12)):
            continue
        torso = math.dist(truth[[5, 6], :2].mean(0), truth[[11, 12], :2].mean(0))
        if torso < 12:
            continue
        x, y, w, h = player["bbox"]
        k = min(.45 * H / h, 3)
        dx, dy = W * .5 - k * (x + w / 2), H * .55 - k * (y + h / 2)
        im = cv2.cvtColor(cv2.imread(os.path.join(root, "img", name)), cv2.COLOR_BGR2RGB)
        frame = cv2.warpAffine(im, np.float32([[k, 0, dx], [0, k, dy]]), (W, H),
                               borderMode=cv2.BORDER_REPLICATE)
        truth[:, :2] = truth[:, :2] * k + (dx, dy)
        torso *= k

        whole = pose.full(frame)
        kp = whole
        for _ in range(2):  # the live tracker re-crops on every frame
            box = next_crop(kp, W, H)
            if box:
                kp = pose.crop(frame, box)
        for label, found in (("whole frame", whole), ("tracked crop", kp)):
            hits[label] += [math.dist(found[j, :2], truth[j, :2]) < .2 * torso
                            for j in ARMS if truth[j, 2] > 0]

        # The racquet in this player's hand, if one is close enough to be it.
        hands = [j for j in (9, 10) if truth[j, 2] > 0]
        boxes = [(b[0] * k + dx, b[1] * k + dy,
                  (b[0] + b[2]) * k + dx, (b[1] + b[3]) * k + dy) for b in rackets]
        if not hands:
            continue
        d, hand, held = min((gap(b, truth[j]), j, b) for b in boxes for j in hands)
        if d > .6 * torso:
            continue
        racquets += 1
        wrist, elbow = kp[hand], kp[hand - 2]
        got = det.best(frame, (wrist[0] - 1.9 * torso, wrist[1] - 1.9 * torso, 3.8 * torso))
        if got[4] < .2 or iou(got, held) < .3:
            continue
        mid = lambda b: ((b[0] + b[2]) / 2, (b[1] + b[3]) / 2)
        real = direction(truth[hand], mid(held))
        seen_err.append(off(direction(wrist, mid(got)), real))
        guess_err.append(off(direction(elbow, wrist), real))

    for label, h in hits.items():
        print(f"arm joints placed right, {label}: {np.mean(h):.0%} of {len(h)}")
    print(f"racquet found: {len(seen_err)} of {racquets}")
    print(f"racquet direction, median error: detector {np.median(seen_err):.0f} deg, "
          f"assuming it continues the forearm {np.median(guess_err):.0f} deg")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
