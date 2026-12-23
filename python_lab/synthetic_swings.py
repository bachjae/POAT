"""Synthetic keypoint-sequence generator.

Labelled match footage can't be bundled, so classifier and segmenter checks run
on swings built in 3D around the player and projected to a camera, which gives
the same foreshortening a real phone sees.

Player frame, in torso lengths from the hip centre: r = to the player's right,
f = towards the net, y = up. A camera at azimuth a (0 = behind the player,
90 = on their right, 180 = facing them) sees image x = r*cos(a) + f*sin(a).
Segments into contact use ease-in interpolation so wrist speed peaks at the
contact keyframe, as in a real accelerating swing.

Image: 1280x720, hip-mid ~(640,360), torso length 100 px, 30 fps.
"""
import math
import random

FPS = 30
TORSO = 100.0
CX, CY = 640.0, 360.0

VIEW_AZIMUTH = {"back": 0.0, "diagonal": 45.0, "side": 90.0, "front": 180.0,
                "side_left": 270.0}
SHOULDER_HALF, HIP_HALF = 0.40, 0.275


def _ease(f, mode):
    if mode == "in":
        return f * f
    if mode == "out":
        return 1.0 - (1.0 - f) * (1.0 - f)
    return f


def _interp(keys, t):
    """keys: [(time, value, ease)] sorted. ease applies to the segment ENDING
    at that key. Values may be scalars or [r, f, y]."""
    if t <= keys[0][0]:
        return keys[0][1]
    if t >= keys[-1][0]:
        return keys[-1][1]
    for i in range(1, len(keys)):
        if t <= keys[i][0]:
            t0, v0 = keys[i - 1][0], keys[i - 1][1]
            t1, v1, ease = keys[i]
            f = _ease((t - t0) / (t1 - t0), ease)
            if isinstance(v0, (list, tuple)):
                return [a + (b - a) * f for a, b in zip(v0, v1)]
            return v0 + (v1 - v0) * f
    return keys[-1][1]


def _elbow_for_angle(shoulder, wrist, target_deg, sign=1.0):
    """Place the elbow so the interior angle S-E-W equals target_deg."""
    dx, dy = wrist[0] - shoulder[0], wrist[1] - shoulder[1]
    d = math.sqrt(dx * dx + dy * dy)
    mid = [shoulder[0] + dx / 2.0, shoulder[1] + dy / 2.0]
    if target_deg >= 178.0 or d < 1e-6:
        return mid
    theta = math.radians(target_deg)
    bone = d / math.sqrt(2.0 - 2.0 * math.cos(theta))
    h = math.sqrt(max(0.0, bone * bone - (d / 2.0) * (d / 2.0)))
    ux, uy = dx / d, dy / d
    return [mid[0] + sign * (-uy) * h, mid[1] + sign * ux * h]


def build_frames(spec, view="side", seed=0, noise=0.0, fps=FPS,
                 lead_s=1.2, tail_s=0.8, hide_nose=False):
    rng = random.Random(seed)
    az = math.radians(VIEW_AZIMUTH[view])
    ca, sa = math.cos(az), math.sin(az)
    hide_nose = hide_nose or view == "back"

    def see(r, f, y):
        return [r * ca + f * sa, y]

    frames = []
    total = lead_s + spec["duration"] + tail_s
    n = int(total * fps)
    for i in range(n):
        t_abs = i / fps
        t = min(max((t_abs - lead_s) / spec["duration"], 0.0), 1.0)
        turn = math.radians(_interp(spec["turn"], t))
        hip_turn = turn * 0.65
        knee_off = _interp(spec["knee"], t)
        wrist = see(*_interp(spec["wrist"], t))
        off_wrist = see(*_interp(spec["off_wrist"], t))

        # Turning clockwise (seen from above) takes the right shoulder back.
        sr, sf = SHOULDER_HALF * math.cos(turn), -SHOULDER_HALF * math.sin(turn)
        r_sho, l_sho = see(sr, sf, 1.0), see(-sr, -sf, 1.0)
        hr, hf = HIP_HALF * math.cos(hip_turn), -HIP_HALF * math.sin(hip_turn)
        r_hip, l_hip = see(hr, hf, 0.0), see(-hr, -hf, 0.0)

        # Eyes stay on the ball: the head faces forward throughout.
        nose = see(0.0, 0.18, 1.35)
        l_eye, r_eye = see(-0.05, 0.15, 1.42), see(0.05, 0.15, 1.42)
        l_ear, r_ear = see(-0.12, 0.0, 1.38), see(0.12, 0.0, 1.38)

        r_elbow = _elbow_for_angle(r_sho, wrist, _interp(spec["elbow"], t), 1.0)
        l_elbow = _elbow_for_angle(l_sho, off_wrist, 140.0, -1.0)
        # Knees bend the way the hips face.
        kr, kf = knee_off * math.sin(hip_turn), knee_off * math.cos(hip_turn)
        l_knee, r_knee = see(-hr + kr, -hf + kf, -0.55), see(hr + kr, hf + kf, -0.55)
        l_ankle, r_ankle = see(-hr, -hf, -1.05), see(hr, hf, -1.05)

        body = [nose, l_eye, r_eye, l_ear, r_ear, l_sho, r_sho, l_elbow,
                r_elbow, off_wrist, wrist, l_hip, r_hip, l_knee, r_knee,
                l_ankle, r_ankle]
        kp = []
        for j, p in enumerate(body):
            nx = p[0] + (rng.random() - 0.5) * 2.0 * noise
            ny = p[1] + (rng.random() - 0.5) * 2.0 * noise
            conf = 0.1 if (hide_nose and j <= 4) else 0.9
            kp.append([round(CX + nx * TORSO, 2), round(CY - ny * TORSO, 2), conf])
        frames.append({"t": int(round(t_abs * 1000.0)), "kp": kp})
    return frames


def _lerp(a, b, t):
    return a + (b - a) * t


def forehand_spec(quality=1.0):
    """quality 1.0 = clean form; lower gives a later contact, a cramped arm, a
    smaller and later shoulder turn (drives the deviation/cue fixtures)."""
    contact_f = _lerp(-0.45, 0.65, quality)
    contact_elbow = _lerp(65.0, 138.0, quality)
    turn_peak = _lerp(15.0, 95.0, quality)
    delay = (1.0 - quality) * 0.3
    return {
        "duration": 1.5,
        "wrist": [
            (0.00, [0.20, 0.50, 0.45], "lin"),
            (0.32, [0.70, 0.00, 0.60], "lin"),
            (0.55, [0.95, -1.00, 0.35], "lin"),
            (0.62, [0.90, contact_f, 0.35], "in"),
            (0.80, [-0.50, 0.50, 1.35], "out"),
            (1.00, [-0.45, 0.40, 1.25], "lin"),
        ],
        "off_wrist": [(0.0, [-0.10, 0.55, 0.45], "lin"), (0.5, [0.10, 0.65, 0.75], "lin"),
                      (0.62, [-0.35, 0.30, 0.70], "lin"), (1.0, [-0.40, 0.30, 0.90], "lin")],
        "turn": [(0.0, 0.0, "lin"), (0.02 + delay, 0.0, "lin"),
                 (0.36 + delay * 0.6, turn_peak, "lin"),
                 (0.56, turn_peak, "lin"), (0.66, 10.0, "lin"), (1.0, -35.0, "lin")],
        "knee": [(0.0, 0.05, "lin"), (0.42, 0.20, "lin"), (0.58, 0.18, "lin"),
                 (0.66, 0.13, "lin"), (1.0, 0.05, "lin")],
        "elbow": [(0.0, 110.0, "lin"), (0.40, 125.0, "lin"), (0.55, 135.0, "lin"),
                  (0.62, contact_elbow, "lin"), (0.82, 90.0, "lin"), (1.0, 90.0, "lin")],
    }


def backhand_spec(quality=1.0):
    """Two-hander: the free hand travels with the racquet hand."""
    contact_f = _lerp(-0.45, 0.65, quality)
    contact_elbow = _lerp(80.0, 155.0, quality)
    turn_peak = _lerp(20.0, 105.0, quality)
    delay = (1.0 - quality) * 0.3
    wrist = [
        (0.00, [0.15, 0.50, 0.45], "lin"),
        (0.32, [-0.35, 0.00, 0.50], "lin"),
        (0.53, [-0.65, -0.80, 0.35], "lin"),
        (0.62, [-0.30, contact_f, 0.35], "in"),
        (0.82, [0.70, 0.40, 1.30], "out"),
        (1.00, [0.65, 0.30, 1.20], "lin"),
    ]
    return {
        "duration": 1.5,
        "wrist": wrist,
        "off_wrist": [(t, [v[0] - 0.10, v[1], v[2] + 0.08], e) for t, v, e in wrist],
        "turn": [(0.0, 0.0, "lin"), (0.02 + delay, 0.0, "lin"),
                 (0.36 + delay * 0.6, -turn_peak, "lin"),
                 (0.54, -turn_peak, "lin"), (0.68, -20.0, "lin"), (1.0, 30.0, "lin")],
        "knee": [(0.0, 0.05, "lin"), (0.40, 0.20, "lin"), (0.55, 0.18, "lin"),
                 (0.66, 0.12, "lin"), (1.0, 0.05, "lin")],
        "elbow": [(0.0, 120.0, "lin"), (0.48, 145.0, "lin"),
                  (0.62, contact_elbow, "lin"), (1.0, 110.0, "lin")],
    }


def serve_spec(quality=1.0):
    contact_y = _lerp(1.30, 2.00, quality)
    contact_elbow = _lerp(85.0, 158.0, quality)
    knee_peak = _lerp(0.02, 0.29, quality)
    return {
        "duration": 1.8,
        "wrist": [
            (0.00, [0.30, 0.35, 0.50], "lin"),
            (0.30, [0.60, -0.40, 1.20], "lin"),       # trophy, both hands up
            (0.54, [0.45, -0.50, 0.95], "lin"),       # racket drop
            (0.62, [0.25, 0.30, contact_y], "in"),    # overhead contact
            (0.85, [-0.40, 0.45, 0.50], "out"),
            (1.00, [-0.35, 0.40, 0.45], "lin"),
        ],
        "off_wrist": [(0.0, [0.10, 0.45, 0.50], "lin"), (0.30, [0.00, 0.50, 1.75], "lin"),
                      (0.55, [-0.10, 0.35, 1.10], "lin"), (0.75, [-0.25, 0.20, 0.60], "lin"),
                      (1.0, [-0.25, 0.20, 0.55], "lin")],
        "turn": [(0.0, 65.0, "lin"), (0.30, 85.0, "lin"), (0.55, 80.0, "lin"),
                 (0.66, 10.0, "lin"), (1.0, -20.0, "lin")],
        "knee": [(0.0, 0.02, "lin"), (0.36, knee_peak, "lin"), (0.50, knee_peak * 0.8, "lin"),
                 (0.62, 0.04, "lin"), (1.0, 0.05, "lin")],
        "elbow": [(0.0, 130.0, "lin"), (0.30, 95.0, "lin"), (0.54, 85.0, "lin"),
                  (0.62, contact_elbow, "lin"), (1.0, 120.0, "lin")],
    }


def volley_spec(quality=1.0):
    contact_f = _lerp(-0.50, 0.70, quality)
    contact_elbow = _lerp(65.0, 140.0, quality)
    turn_peak = _lerp(5.0, 40.0, quality)
    knee_peak = _lerp(0.02, 0.18, quality)
    return {
        "duration": 0.9,
        "wrist": [
            (0.00, [0.15, contact_f - 0.35, 0.80], "lin"),
            (0.45, [0.75, contact_f - 0.60, 1.10], "lin"),   # compact set
            (0.57, [0.55, contact_f, 0.80], "in"),           # punch
            (0.75, [0.50, contact_f + 0.05, 0.75], "out"),
            (1.00, [0.30, contact_f - 0.10, 0.75], "lin"),
        ],
        "off_wrist": [(0.0, [-0.15, 0.45, 0.75], "lin"), (1.0, [-0.30, 0.45, 0.80], "lin")],
        "turn": [(0.0, 0.0, "lin"), (0.38, turn_peak, "lin"), (0.56, turn_peak, "lin"),
                 (0.72, 10.0, "lin"), (1.0, 0.0, "lin")],
        "knee": [(0.0, 0.10, "lin"), (0.4, knee_peak, "lin"), (1.0, 0.10, "lin")],
        "elbow": [(0.0, 110.0, "lin"), (0.45, 115.0, "lin"), (0.56, contact_elbow, "lin"),
                  (1.0, 120.0, "lin")],
    }


SPECS = {
    "forehand": forehand_spec,
    "backhand": backhand_spec,
    "serve": serve_spec,
    "volley": volley_spec,
}


def make(stroke, view="side", seed=0, noise=0.0, quality=1.0, hide_nose=False):
    return build_frames(SPECS[stroke](quality), view=view, seed=seed,
                        noise=noise, hide_nose=hide_nose)
