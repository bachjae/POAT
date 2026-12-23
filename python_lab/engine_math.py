"""Reference implementation of the RallyCoach technique engine.

This is the frozen math that gets ported 1:1 to Dart (lib/core/engine/).
Pure Python (no numpy) so every operation has an exact Dart equivalent;
the shared test vectors assert parity within ±0.5.

Keypoint indices follow MoveNet SinglePose (17 points):
 0 nose 1 l_eye 2 r_eye 3 l_ear 4 r_ear 5 l_shoulder 6 r_shoulder
 7 l_elbow 8 r_elbow 9 l_wrist 10 r_wrist 11 l_hip 12 r_hip
 13 l_knee 14 r_knee 15 l_ankle 16 r_ankle

A frame is {"t": ms, "kp": [[x, y, conf] * 17]} with image-space coords
(x right, y DOWN — as MoveNet emits). Normalization flips y up.
"""
import math

NOSE, L_SHOULDER, R_SHOULDER = 0, 5, 6
L_ELBOW, R_ELBOW, L_WRIST, R_WRIST = 7, 8, 9, 10
L_HIP, R_HIP, L_KNEE, R_KNEE, L_ANKLE, R_ANKLE = 11, 12, 13, 14, 15, 16

MIN_CONF = 0.3

VIEW_SIDE_LEFT = "side_left"
VIEW_SIDE_RIGHT = "side_right"
VIEW_FRONT = "front"
VIEW_BACK = "back"
VIEW_DIAG_LEFT = "diagonal_left"
VIEW_DIAG_RIGHT = "diagonal_right"


def _mid(a, b):
    return [(a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0]


def _dist(a, b):
    return math.sqrt((a[0] - b[0]) ** 2 + (a[1] - b[1]) ** 2)


def _angle_deg(a, b, c):
    """Interior angle at b (degrees, 0..180)."""
    v1 = [a[0] - b[0], a[1] - b[1]]
    v2 = [c[0] - b[0], c[1] - b[1]]
    n1 = math.sqrt(v1[0] ** 2 + v1[1] ** 2)
    n2 = math.sqrt(v2[0] ** 2 + v2[1] ** 2)
    if n1 < 1e-9 or n2 < 1e-9:
        return 0.0
    cosv = (v1[0] * v2[0] + v1[1] * v2[1]) / (n1 * n2)
    cosv = max(-1.0, min(1.0, cosv))
    return math.degrees(math.acos(cosv))


# ---------------------------------------------------------------- Normalizer

def normalize_frame(kp):
    """SPEC §5: translate hip-mid to origin, scale by torso length, flip y up.

    Returns {"kp": [[x,y]*17], "torso": float, "view": str,
             "shoulder_width_ratio": float} or None if core joints missing.
    """
    for idx in (L_SHOULDER, R_SHOULDER, L_HIP, R_HIP):
        if kp[idx][2] < MIN_CONF:
            return None
    hip_mid = _mid(kp[L_HIP], kp[R_HIP])
    sho_mid = _mid(kp[L_SHOULDER], kp[R_SHOULDER])
    torso = _dist(hip_mid, sho_mid)
    if torso < 1e-6:
        return None
    out = []
    for p in kp:
        out.append([(p[0] - hip_mid[0]) / torso, -(p[1] - hip_mid[1]) / torso])
    view, ratio = classify_view(kp, torso)
    return {"kp": out, "torso": torso, "view": view, "shoulder_width_ratio": ratio}


def classify_view(kp, torso):
    """View bucket from shoulder-width foreshortening + nose visibility.

    ratio = shoulder width / torso length. Facing camera squarely the
    shoulder line is unforeshortened (ratio ≳ 0.75); fully side-on it
    collapses (ratio ≲ 0.45).
    """
    width = _dist(kp[L_SHOULDER], kp[R_SHOULDER])
    ratio = width / torso
    nose_visible = kp[NOSE][2] >= MIN_CONF
    # In image space (x right): for a side-on player facing left, the nose
    # sits left of the shoulder midpoint.
    sho_mid_x = (kp[L_SHOULDER][0] + kp[R_SHOULDER][0]) / 2.0
    nose_left = kp[NOSE][0] < sho_mid_x
    if ratio >= 0.75:
        return (VIEW_FRONT if nose_visible else VIEW_BACK), ratio
    if ratio <= 0.45:
        return (VIEW_SIDE_LEFT if nose_left else VIEW_SIDE_RIGHT), ratio
    return (VIEW_DIAG_LEFT if nose_left else VIEW_DIAG_RIGHT), ratio


def mirror_normalized(nkp):
    """Mirror a normalized frame for left-handed players: negate x and swap L/R."""
    swap = {0: 0, 1: 2, 2: 1, 3: 4, 4: 3, 5: 6, 6: 5, 7: 8, 8: 7,
            9: 10, 10: 9, 11: 12, 12: 11, 13: 14, 14: 13, 15: 16, 16: 15}
    out = [None] * 17
    for i in range(17):
        src = nkp[swap[i]]
        out[i] = [-src[0], src[1]]
    return out


def joint_angles(nkp):
    """Relative joint angles (view-robust per SPEC §5) from a normalized frame.

    Dominant side is RIGHT after handedness mirroring.
    """
    sho_mid = _mid(nkp[L_SHOULDER], nkp[R_SHOULDER])
    hip_mid = [0.0, 0.0]
    trunk_dx = sho_mid[0] - hip_mid[0]
    trunk_dy = sho_mid[1] - hip_mid[1]
    trunk_tilt = abs(math.degrees(math.atan2(trunk_dx, trunk_dy)))
    return {
        "elbow_angle": _angle_deg(nkp[R_SHOULDER], nkp[R_ELBOW], nkp[R_WRIST]),
        "knee_flexion": _angle_deg(nkp[R_HIP], nkp[R_KNEE], nkp[R_ANKLE]),
        "trunk_tilt": trunk_tilt,
        "wrist_x": nkp[R_WRIST][0],
        "wrist_y": nkp[R_WRIST][1],
        "wrist_height": nkp[R_WRIST][1],  # torso units above hip-mid
    }


# ------------------------------------------------------------------ Body yaw
#
# How far the body has turned about its vertical axis, read from how narrow
# the shoulders look. The shoulder line is SHOULDER_WIDTH torso lengths long;
# seen from behind it spans +SHOULDER_WIDTH in x, side-on it collapses to 0 and
# facing the camera it spans -SHOULDER_WIDTH:
#
#     yaw = acos((right_x - left_x) / width)     0 behind, 90 side-on, 180 front
#
# Widths are the ~80th percentile over 319 hand-labelled tennis players in
# COCO (shoulders .76-.89, hips .52-.63 torso lengths).
SHOULDER_WIDTH = 0.80
HIP_WIDTH = 0.55


def body_yaw(frames, i, left=L_SHOULDER, right=R_SHOULDER, width=SHOULDER_WIDTH,
             half=2):
    """Yaw in degrees at frame i, averaged over i +/- half frames."""
    lo = max(0, i - half)
    hi = min(len(frames) - 1, i + half)
    total = 0.0
    for j in range(lo, hi + 1):
        kp = frames[j]["kp"]
        total += kp[right][0] - kp[left][0]
    c = total / (hi - lo + 1) / width
    return math.degrees(math.acos(max(-1.0, min(1.0, c))))


def body_turn(frames, a, i, left=L_SHOULDER, right=R_SHOULDER,
              width=SHOULDER_WIDTH):
    """Signed turn in degrees from frame a to frame i.

    Positive when yaw grew. acos folds at 0 and 180, so a turn that runs
    through "square to the camera" and out the other side is unfolded.
    """
    start = body_yaw(frames, a, left, right, width)
    end = body_yaw(frames, i, left, right, width)
    lo, hi = min(start, end), max(start, end)
    for j in range(a, i + 1):
        y = body_yaw(frames, j, left, right, width)
        lo, hi = min(lo, y), max(hi, y)
    if lo < 25.0 and start - lo > 15.0 and end - lo > 15.0:
        return -(start + end)
    if hi > 155.0 and hi - start > 15.0 and hi - end > 15.0:
        return 360.0 - start - end
    return end - start


# ------------------------------------------------------------------- Racquet
#
# The camera's racquet detector gives `[handle, throat, tip]` at contact when it
# can see the racquet. Racquet metrics are scored ONLY from that reading: on 151
# labelled tennis photos the detector's shaft direction was within ~3 degrees,
# while assuming the racquet continues the forearm was ~40 degrees out.
# `racquet_pose` (that forearm assumption) is kept for judging whether a motion
# was a swing at all. The torso is 1.0 (~0.5 m) and a racquet is ~0.685 m.
RACQUET_LEN = 1.35
RACQUET_THROAT_FRAC = 0.32


def racquet_pose(nkp):
    """Forearm-extension guess at [handle, throat, tip] in normalized units
    (dominant = right wrist after handedness mirroring)."""
    wrist = nkp[R_WRIST]
    elbow = nkp[R_ELBOW]
    dx, dy = wrist[0] - elbow[0], wrist[1] - elbow[1]
    norm = math.sqrt(dx * dx + dy * dy)
    if norm < 1e-9:
        ux, uy = 0.0, 1.0  # degenerate forearm -> assume racquet points up
    else:
        ux, uy = dx / norm, dy / norm
    handle = [wrist[0], wrist[1]]
    throat = [wrist[0] + ux * RACQUET_LEN * RACQUET_THROAT_FRAC,
              wrist[1] + uy * RACQUET_LEN * RACQUET_THROAT_FRAC]
    tip = [wrist[0] + ux * RACQUET_LEN, wrist[1] + uy * RACQUET_LEN]
    return [handle, throat, tip]


def racquet_angle_deg(pose):
    """Shaft angle from vertical (court-up), 0..180 deg. 0 = tip points
    straight up, 90 = shaft horizontal, 180 = tip points down. This is the
    racquet's orientation relative to the body's vertical axis — what the
    coach means by 'where the racquet face is pointing' (the open/closed face
    twist itself needs a real detector and is documented as not pose-sensible).
    """
    handle, _throat, tip = pose
    sx, sy = tip[0] - handle[0], tip[1] - handle[1]
    return abs(math.degrees(math.atan2(sx, sy)))


# A racquet pointing at the camera projects to a stub whose angle is noise.
MIN_VISIBLE_SHAFT = 0.6


def with_racquet(measured, racquet):
    """Copy of `measured` with contact metrics from a detected racquet."""
    out = {phase: dict(v) for phase, v in measured.items()}
    if _dist(racquet[0], racquet[2]) >= MIN_VISIBLE_SHAFT:
        out["contact"]["racquet_angle"] = racquet_angle_deg(racquet)
    out["contact"]["racquet_height"] = racquet[2][1]
    return out


def racquet_confidence(frames, shot):
    """How plausible it is, from the arm alone, that this was a racquet swing
    (0..1). A stroke sweeps the hand through a long arc with an extending arm;
    a gesture keeps the hand near the body."""
    s, e, p = shot["start"], shot["end"], shot["peak"]
    tip_path = 0.0
    prev = racquet_pose(frames[s]["kp"])[2]
    for i in range(s + 1, e + 1):
        cur = racquet_pose(frames[i]["kp"])[2]
        tip_path += _dist(prev, cur)
        prev = cur
    # A full stroke sweeps the head several torso lengths; ~3.5 units saturates.
    sweep_term = max(0.0, min(1.0, tip_path / 3.5))
    contact_elbow = joint_angles(frames[p]["kp"])["elbow_angle"]
    ext_term = max(0.0, min(1.0, (contact_elbow - 70.0) / 80.0))
    return max(0.0, min(1.0, 0.65 * sweep_term + 0.35 * ext_term))


# ------------------------------------------------------------- Shot detector

def wrist_speeds(frames):
    """Dominant (right after mirroring) wrist speed in torso-units/second
    between consecutive normalized frames. speeds[i] is speed at frame i
    (speeds[0] = 0)."""
    speeds = [0.0]
    for i in range(1, len(frames)):
        a, b = frames[i - 1], frames[i]
        dt = (b["t"] - a["t"]) / 1000.0
        if dt <= 0:
            speeds.append(0.0)
            continue
        d = _dist(a["kp"][R_WRIST], b["kp"][R_WRIST])
        speeds.append(d / dt)
    return speeds


def validate_shot_window(frames, shot, speeds, needs_follow_through=True):
    """Kinematic sanity gates over a candidate swing window (SPEC §6).

    Rejects tracking glitches without rejecting real swings. The window span
    is parameter-determined (peak ± `window` frames ≈ 3 s at 30 fps), so the
    duration gate only catches dropped-frame blowups, and the post/pre speed
    ratio only catches one-sided windows (post-peak tracking loss); real
    follow-throughs are routinely FASTER than the windup (ratio > 1).
    1. Wall-clock span must be 400–4000 ms.
    2. Apex shape: speed at peak±3 frames must drop below 85% of the peak.
    3. Post/pre mean-speed ratio must stay within [0.05, 5.0] (only once the
       follow-through is in the buffer).
    """
    s, p, e = shot["start"], shot["peak"], shot["end"]
    duration_ms = frames[e]["t"] - frames[s]["t"]
    if duration_ms < 400 or duration_ms > 4000:
        return False
    peak_speed = speeds[p]
    if peak_speed <= 0:
        return False
    left = max(s, p - 3)
    right = min(e, p + 3)
    if speeds[left] >= 0.85 * peak_speed or speeds[right] >= 0.85 * peak_speed:
        return False
    if not needs_follow_through:
        return True
    pre = speeds[s:p]
    post = speeds[p + 1:e + 1]
    if pre and post and sum(pre) > 0:
        ratio = (sum(post) / len(post)) / (sum(pre) / len(pre))
        if ratio < 0.05 or ratio > 5.0:
            return False
    return True


def detect_shots(frames, base_threshold=6.0, window=45, min_gap=30,
                 needs_follow_through=True):
    """Find swing events: wrist-speed peaks above an adaptive threshold.

    frames: list of {"t": ms, "kp": normalized 17x[x,y]} (already normalized,
    handedness-mirrored). Returns list of
    {"peak": i, "start": s, "end": e, "peak_speed": v}, each validated by
    validate_shot_window.
    """
    speeds = wrist_speeds(frames)
    n = len(speeds)
    if n < 10:
        return []
    mean = sum(speeds) / n
    var = sum((s - mean) ** 2 for s in speeds) / n
    std = math.sqrt(var)
    threshold = max(base_threshold, mean + 2.5 * std)
    shots = []
    i = 1
    while i < n - 1:
        if speeds[i] >= threshold and speeds[i] >= speeds[i - 1] and speeds[i] >= speeds[i + 1]:
            if shots and i - shots[-1]["peak"] < min_gap:
                if speeds[i] > shots[-1]["peak_speed"]:
                    shots[-1] = {"peak": i, "start": max(0, i - window),
                                 "end": min(n - 1, i + window), "peak_speed": speeds[i]}
                i += 1
                continue
            shots.append({"peak": i, "start": max(0, i - window),
                          "end": min(n - 1, i + window), "peak_speed": speeds[i]})
        i += 1
    return [sh for sh in shots
            if validate_shot_window(frames, sh, speeds, needs_follow_through)]


def _clamp1(v):
    return max(-1.0, min(1.0, v))


def classify_shot(frames, shot, allowed=()):
    """Stroke label and confidence (0..1). Frames normalized, dominant = right.

    allowed: strokes the player said they are practising (empty = any). With
    one entry there is nothing to decide.

    Serve:  both wrists above the shoulders before contact, hit overhead.
    Volley: short hand path and little body turn.
    Forehand/backhand, from three signs that fail in different camera views:
      turn  - a right-hander's forehand coils clockwise. Seen from the side
              that opens or closes the shoulders depending on which way the
              player faces in the image. Blind from straight behind/in front.
      side  - which side of the body the hand loads on. Blind from the side.
      hands - on a backhand the free hand stays on the racquet.
    """
    if len(allowed) == 1:
        return allowed[0], 1.0

    def ok(stroke):
        return not allowed or stroke in allowed

    s, p = shot["start"], shot["peak"]
    peak_kp = frames[p]["kp"]
    both_up = 0
    for i in range(s, p + 1):
        kp = frames[i]["kp"]
        if (kp[L_WRIST][1] > kp[L_SHOULDER][1] and kp[R_WRIST][1] > kp[R_SHOULDER][1]):
            both_up += 1
    if ok("serve") and both_up > 0 and peak_kp[R_WRIST][1] > peak_kp[NOSE][1]:
        return "serve", min(1.0, 0.4 + both_up / 10.0)

    bw = backswing_frame(frames, s, p)
    turn = body_turn(frames, s, bw)
    if ok("volley"):
        xs = [frames[i]["kp"][R_WRIST][0] for i in range(s, p + 1)]
        ys = [frames[i]["kp"][R_WRIST][1] for i in range(s, p + 1)]
        reach = _dist([min(xs), min(ys)], [max(xs), max(ys)])
        if (reach < 1.0 and abs(turn) < 55.0) or not (ok("forehand") or ok("backhand")):
            return "volley", max(0.1, min(1.0, (0.85 - reach) / 0.35))
    if not ok("backhand"):
        return "forehand", 0.6
    if not ok("forehand"):
        return "backhand", 0.6

    start_yaw = math.radians(body_yaw(frames, s))
    facing = 0.0
    for i in range(s, min(p, s + 4) + 1):
        kp = frames[i]["kp"]
        facing += kp[NOSE][0] - (kp[L_SHOULDER][0] + kp[R_SHOULDER][0]) / 2.0
    turn_sign = 1.0 if facing >= 0.0 else -1.0
    square = math.cos(start_yaw)
    side_sign = 1.0 if square >= 0.0 else -1.0
    kp = frames[bw]["kp"]
    turn_ev = _clamp1(turn * turn_sign / 45.0) * math.sin(start_yaw)
    side_ev = _clamp1(kp[R_WRIST][0] * side_sign / 0.6) * abs(square)
    hands_ev = _clamp1((_dist(kp[L_WRIST], kp[R_WRIST]) - 0.45) / 0.45)
    score = turn_ev + side_ev + 0.6 * hands_ev
    return ("forehand" if score >= 0.0 else "backhand"), min(1.0, abs(score))


# ----------------------------------------------------------- Phase segmenter

def backswing_frame(frames, start, peak):
    """Wrist rearmost point: frame in [start, peak] with min projection of the
    wrist onto the swing direction at peak."""
    if peak - start < 2:
        return start
    a = frames[max(start, peak - 3)]["kp"][R_WRIST]
    b = frames[peak]["kp"][R_WRIST]
    dx, dy = b[0] - a[0], b[1] - a[1]
    norm = math.sqrt(dx * dx + dy * dy)
    if norm < 1e-9:
        return start
    dx, dy = dx / norm, dy / norm
    best_i, best_v = start, float("inf")
    for i in range(start, peak + 1):
        w = frames[i]["kp"][R_WRIST]
        v = w[0] * dx + w[1] * dy
        if v < best_v:
            best_v, best_i = v, i
    return best_i


# Below this the shoulders did not really turn, so "when did the turn start"
# has no answer.
MIN_TURN_DEG = 20.0


def turn_onset(frames, start, backswing):
    """Frame where the shoulders start turning towards the backswing: the last
    one still within a fifth of the final turn. None without a clear turn."""
    total = abs(body_turn(frames, start, backswing))
    if total < MIN_TURN_DEG:
        return None
    for i in range(backswing, start, -1):
        if abs(body_turn(frames, start, i)) < 0.2 * total:
            return i
    return start


def serve_backswing_frame(frames, start, peak):
    """Serve: racket-drop = lowest wrist point AFTER the trophy and before
    contact. Trophy = first frame the dominant wrist rises above shoulder
    height. (The generic rearmost-projection rule picks the address stance for
    serves, so this overrides it.)"""
    if peak - start < 2:
        return start
    trophy_i = start
    for i in range(start, peak + 1):
        kp = frames[i]["kp"]
        sho_mid_y = (kp[L_SHOULDER][1] + kp[R_SHOULDER][1]) / 2.0
        if kp[R_WRIST][1] >= sho_mid_y:
            trophy_i = i
            break
    best_i, best_y = trophy_i, float("inf")
    for i in range(trophy_i, peak + 1):
        y = frames[i]["kp"][R_WRIST][1]
        if y < best_y:
            best_y, best_i = y, i
    return best_i


def segment_phases(frames, shot, stroke="forehand"):
    """Boundary events per SPEC §7. Returns frame indices."""
    s, p, e = shot["start"], shot["peak"], shot["end"]
    if stroke == "serve":
        bw = serve_backswing_frame(frames, s, p)
    else:
        bw = backswing_frame(frames, s, p)
    # Servers start side-on, so a serve has no turn to time.
    prep = None if stroke == "serve" else turn_onset(frames, s, bw)
    speeds = wrist_speeds(frames)
    peak_speed = speeds[p]
    follow_end = e
    for i in range(p + 1, e + 1):
        if speeds[i] < 0.2 * peak_speed:
            follow_end = i
            break
    # Serve: find the toss frame — the index where the tossing arm (left
    # wrist) is highest relative to the racket arm (right wrist), scanned
    # from shot start to the trophy position.
    toss_frame = None
    if stroke == "serve":
        trophy_i = s
        for i in range(s, p + 1):
            kp = frames[i]["kp"]
            sho_mid_y = (kp[L_SHOULDER][1] + kp[R_SHOULDER][1]) / 2.0
            if kp[R_WRIST][1] >= sho_mid_y:
                trophy_i = i
                break
        max_div = float("-inf")
        for i in range(s, trophy_i + 1):
            kp = frames[i]["kp"]
            div = kp[L_WRIST][1] - kp[R_WRIST][1]
            if div > max_div:
                max_div = div
                toss_frame = i
    return {"address": s, "prep": prep, "backswing": bw, "contact": p,
            "follow_end": follow_end, "toss_frame": toss_frame}


# ----------------------------------------------------------------- Scoring

def deepest_knee_bend(frames, start, end):
    """Smallest hitting-side knee angle on the way to contact, over 3-frame
    means. Knees bend towards wherever the hips face, so a single camera only
    sees the bend for part of the swing; taking the deepest moment means
    "bend your knees" is said only when the legs stayed straight throughout.
    """
    knees = [joint_angles(frames[i]["kp"])["knee_flexion"]
             for i in range(start, end + 1)]
    if len(knees) < 3:
        return min(knees)
    return min((knees[i - 1] + knees[i] + knees[i + 1]) / 3.0
               for i in range(1, len(knees) - 1))


def measure_metrics(frames, phases):
    """Measured values per phase used by the scorer. A value that this swing
    or this camera can't give is left out rather than guessed.

    Preparation quality is the LOADED position, so it is measured at the
    backswing frame; the prep onset index feeds timing only.
    """
    a, bw, ct = phases["address"], phases["backswing"], phases["contact"]
    bw_a = joint_angles(frames[bw]["kp"])
    ct_a = joint_angles(frames[ct]["kp"])
    ft_a = joint_angles(frames[phases["follow_end"]]["kp"])
    turn = abs(body_turn(frames, a, bw))
    hip_turn = abs(body_turn(frames, a, bw, L_HIP, R_HIP, HIP_WIDTH))
    # The hand moves forward from backswing to contact, which says which way
    # "in front" points in the image.
    forward = 1.0 if ct_a["wrist_x"] >= bw_a["wrist_x"] else -1.0
    result = {
        "preparation": {
            "shoulder_turn": turn,
            "knee_flexion": deepest_knee_bend(frames, a, ct),
            "trunk_tilt": bw_a["trunk_tilt"],
        },
        "backswing": {
            "elbow_angle": bw_a["elbow_angle"],
            "hip_shoulder_sep": abs(turn - hip_turn),
            "shoulder_turn": turn,
        },
        "contact": {
            "elbow_angle": ct_a["elbow_angle"],
            "contact_in_front": ct_a["wrist_x"] * forward,
            "contact_height": ct_a["wrist_height"],
        },
        "follow_through": {
            "wrist_finish_height": ft_a["wrist_height"],
            "trunk_tilt": ft_a["trunk_tilt"],
        },
    }
    if phases["prep"] is not None:
        result["timing"] = {"prep_before_contact_ms": float(
            frames[ct]["t"] - frames[phases["prep"]]["t"])}
    # Serve toss metrics: measured at the bimanual divergence peak frame.
    if phases.get("toss_frame") is not None:
        tf = phases["toss_frame"]
        left_wrist_y = frames[tf]["kp"][L_WRIST][1]
        right_wrist_y = frames[tf]["kp"][R_WRIST][1]
        result["preparation"]["toss_height"] = left_wrist_y
        result["preparation"]["wrist_divergence"] = left_wrist_y - right_wrist_y
    return result


def score_metric(value, ideal, tolerance=None):
    """100 inside [lo,hi]; linear falloff to 0 at `tolerance` beyond the edge
    (default tolerance = range width)."""
    lo, hi = ideal
    if tolerance is None:
        tolerance = hi - lo
    if tolerance <= 0:
        tolerance = 1.0
    if lo <= value <= hi:
        return 100.0
    dev = (lo - value) if value < lo else (value - hi)
    return max(0.0, 100.0 - (dev / tolerance) * 100.0)


def score_shot(measured, reference, view):
    """Weighted phase scores → 0-100 shot score + deviation list for cues.

    reference: the skill-tier node {"phases": {...}, "timing": {...}}.
    Metrics whose `views` don't include the current view are skipped (SPEC §5).
    Returns {"score": float, "phase_scores": {...}, "deviations": [...]}.
    """
    phase_scores = {}
    deviations = []
    total_w, total_ws = 0.0, 0.0
    for phase, spec in reference["phases"].items():
        p_w, p_ws = 0.0, 0.0
        for metric in spec["metrics"]:
            views = metric["views"]
            if not _view_allowed(view, views):
                continue
            mid = metric["id"]
            if phase not in measured or mid not in measured[phase]:
                continue
            value = measured[phase][mid]
            sc = score_metric(value, metric["ideal"], metric.get("tolerance"))
            w = metric["weight"]
            p_w += w
            p_ws += w * sc
            if sc < 100.0:
                lo, hi = metric["ideal"]
                direction = "low" if value < lo else "high"
                deviations.append({
                    "phase": phase, "id": mid, "value": round(value, 2),
                    "ideal": metric["ideal"], "direction": direction,
                    "severity": round((100.0 - sc) / 100.0, 4),
                    "weight": w,
                    "cue": metric["cue_low"] if direction == "low" else metric["cue_high"],
                })
        if p_w > 0:
            phase_scores[phase] = p_ws / p_w
            total_w += p_w
            total_ws += p_ws
    timing_ref = reference.get("timing", {})
    if "prep_before_contact_ms" in timing_ref and "timing" in measured:
        v = measured["timing"]["prep_before_contact_ms"]
        sc = score_metric(v, timing_ref["prep_before_contact_ms"])
        phase_scores["timing"] = sc
        total_w += 0.5
        total_ws += 0.5 * sc
        if sc < 100.0:
            lo, hi = timing_ref["prep_before_contact_ms"]
            deviations.append({
                "phase": "timing", "id": "prep_before_contact_ms",
                "value": round(v, 2), "ideal": [lo, hi],
                "direction": "low" if v < lo else "high",
                "severity": round((100.0 - sc) / 100.0, 4), "weight": 0.5,
                "cue": "start the preparation earlier" if v < lo
                       else "don't rush — let the swing breathe",
            })
    score = (total_ws / total_w) if total_w > 0 else 0.0
    deviations.sort(key=lambda d: -(d["severity"] * d["weight"]))
    return {"score": score, "phase_scores": phase_scores, "deviations": deviations}


def _view_allowed(view, views):
    for v in views:
        if v == view:
            return True
        if v == "diagonal_*" and view.startswith("diagonal"):
            return True
        if v == "side_*" and view.startswith("side"):
            return True
    return False


# ----------------------------------------------------------------- Footwork

def analyze_footwork_window(frames, raw_hip_x, torso):
    """Continuous metrics for one 10s window (SPEC §7).

    frames: normalized frames in the window. raw_hip_x: image-space hip-mid x
    per frame; torso: image-space torso length (for converting lateral motion
    to torso units — normalization removes global translation).
    Returns {"split_step_rate": hops/s, "stance_width": torso units,
             "recovery_steps": direction changes}.
    """
    n = len(frames)
    if n < 5:
        return {"split_step_rate": 0.0, "stance_width": 0.0, "recovery_steps": 0.0}
    width_sum = 0.0
    ankle_y = []
    for f in frames:
        kp = f["kp"]
        width_sum += abs(kp[L_ANKLE][0] - kp[R_ANKLE][0])
        ankle_y.append((kp[L_ANKLE][1] + kp[R_ANKLE][1]) / 2.0)
    stance_width = width_sum / n

    base = sum(ankle_y) / n
    hops = 0
    in_hop = False
    for y in ankle_y:
        if y > base + 0.06:
            if not in_hop:
                hops += 1
                in_hop = True
        else:
            in_hop = False
    dur_s = (frames[-1]["t"] - frames[0]["t"]) / 1000.0
    split_step_rate = hops / dur_s if dur_s > 0 else 0.0

    steps = 0
    prev_dir = 0
    for i in range(1, n):
        dx = (raw_hip_x[i] - raw_hip_x[i - 1]) / torso
        if abs(dx) < 0.01:
            continue
        d = 1 if dx > 0 else -1
        if prev_dir != 0 and d != prev_dir:
            steps += 1
        prev_dir = d
    return {"split_step_rate": split_step_rate,
            "stance_width": stance_width,
            "recovery_steps": float(steps)}


# ----------------------------------------------------------- Cue prioritizer

def pick_cue(deviations, recent_metric_ids, recurrence_counts):
    """Highest weight × severity × recurrence, suppressing recently spoken
    metric ids (SPEC §8). recurrence_counts: metric_id -> occurrences in the
    last 10 shots. Returns the chosen deviation dict or None."""
    best, best_v = None, -1.0
    for d in deviations:
        if d["id"] in recent_metric_ids:
            continue
        rec = 1.0 + 0.15 * float(recurrence_counts.get(d["id"], 0))
        v = d["weight"] * d["severity"] * rec
        if v > best_v:
            best_v, best = v, d
    return best
