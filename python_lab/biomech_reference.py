"""Biomechanics reference library builder.

Encodes per-stroke, per-skill-tier, per-phase ideal ranges from published
coaching literature (ITF/USPTA coaching manuals, Elliott et al. biomechanics
studies) and emits the reference JSONs the app bundles in assets/reference/.

Angle conventions (degrees):
  - elbow_angle: interior angle shoulder-elbow-wrist (180 = straight arm)
  - knee_flexion: interior angle hip-knee-ankle (180 = straight leg)
  - trunk_tilt: deviation of shoulder-mid->hip-mid line from vertical
  - shoulder_turn: rotation of the shoulder line relative to its address angle
  - hip_shoulder_sep: shoulder_turn minus hip_turn (X-factor)
Timing in milliseconds before contact.

NOTE on conventions vs the literature: sports-science papers report JOINT
FLEXION (0 = straight), whereas this engine uses the INTERIOR angle
(180 = straight). Convert with interior = 180 - flexion. Example: a serve
front-knee flexion of 64.5 deg at the trophy == ~115.5 deg interior, which
sits inside the serve preparation knee_flexion band below.

SOURCES (the human-readable dossier with full citations and the
metric-by-metric coaching knowledge lives in
docs/TENNIS_COACHING_KNOWLEDGE.md and assets/reference/coaching_knowledge.json):
  [S1] Kovacs & Ellenbecker, "An 8-Stage Model for Evaluating the Tennis
       Serve" (PMC3445225) - serve phases; trophy = max knee flexion + lowest
       elbow; contact ~100-110 deg arm abduction.
  [S2] "Kinematics characteristics ... during tennis serve: systematic review
       and meta-analysis", Frontiers 2024 (PMC11260724) - front-knee flexion
       at trophy 64.5 +/- 9.7 deg; elbow flexion at impact 30.1 +/- 15.9 deg
       (~150 deg interior).
  [S3] Knudson/Elliott, "Biomechanics and tennis" (PMC2577481) - kinetic chain,
       proximal-to-distal sequencing, groundstroke power.
  [S4] One- vs two-handed backhand kinematics (PMC3588639) - contact in front
       ~0.59 m (1H) vs ~0.40 m (2H); open vs closed kinetic chain.
  [S5] Landlinger et al. 2010, JSSM (PMC3761808) - forehand shoulders ~27 deg
       past the hips in ATP-ranked men, ~33 deg in strong juniors.
  [S6] The Effects of Knee Flexion on Serve Performance
       (PMC8398391) - deeper bend -> more vertical drive and serve speed.
Each stroke block below is annotated with the [S#] it draws on.

Run: python3 biomech_reference.py  (writes ../assets/reference/*.json)
"""
import json
import os

OUT_DIR = os.path.join(os.path.dirname(__file__), "..", "assets", "reference")

ALL_VIEWS = ["side_left", "side_right", "front", "back", "diagonal_left", "diagonal_right"]
SIDE = ["side_left", "side_right"]
# Knee bend and contact depth happen towards the net, so they vanish when the
# camera looks along the court.
SIDE_DIAG = ["side_left", "side_right", "diagonal_left", "diagonal_right"]


def m(mid, ideal, weight, views, cue_low, cue_high, tolerance=None):
    """Metric entry. tolerance = degrees beyond ideal range at which score hits 0
    (defaults to the ideal range width)."""
    entry = {
        "id": mid,
        "ideal": ideal,
        "weight": weight,
        "views": views,
        "cue_low": cue_low,
        "cue_high": cue_high,
    }
    if tolerance is not None:
        entry["tolerance"] = tolerance
    return entry


def scale_ranges(phases, widen):
    """Beginner tiers get wider ideal bands; advanced narrower."""
    out = {}
    for phase, spec in phases.items():
        metrics = []
        for mm in spec["metrics"]:
            lo, hi = mm["ideal"]
            mid = (lo + hi) / 2.0
            half = (hi - lo) / 2.0 * widen
            mm2 = dict(mm)
            mm2["ideal"] = [round(mid - half, 1), round(mid + half, 1)]
            metrics.append(mm2)
        out[phase] = {"metrics": metrics}
    return out


# Bands are where good players sit, with room for one-camera error: joint angles
# are read from a flat image, so they are wider than the lab figures they are
# centred on. Beginner tiers widen them further.

# ---- Forehand: racket arm anywhere from the double bend (~120) to the straight
# arm (~170) at contact; shoulders past side-on, 25-35 deg ahead of the hips [S5].
FOREHAND_PHASES = {
    "preparation": {
        "metrics": [
            m("shoulder_turn", [60, 130], 0.35, ALL_VIEWS,
              "earlier turn", "shorter turn", 50),
            m("knee_flexion", [60, 158], 0.20, SIDE_DIAG,
              "stand taller", "bend your knees", 20),
            m("trunk_tilt", [0, 20], 0.10, ALL_VIEWS,
              "stay balanced", "stay upright", 20),
        ]
    },
    "backswing": {
        "metrics": [
            m("elbow_angle", [90, 165], 0.10, ALL_VIEWS,
              "give the arm space", "relax the arm", 40),
            m("hip_shoulder_sep", [10, 45], 0.10, ["front", "back"],
              "shoulders past hips", "less twist"),
        ]
    },
    "contact": {
        "metrics": [
            m("elbow_angle", [110, 175], 0.30, ALL_VIEWS,
              "reach out more", "soften the elbow", 45),
            m("contact_in_front", [0.35, 1.1], 0.35, SIDE,
              "hit it earlier", "let it come", 0.6),
        ]
    },
    "follow_through": {
        "metrics": [
            m("wrist_finish_height", [0.7, 1.9], 0.20, ALL_VIEWS,
              "finish higher", "relax the finish", 0.7),
            m("trunk_tilt", [0, 25], 0.10, ALL_VIEWS,
              "stay balanced", "stay balanced", 20),
        ]
    },
}

# ---- Backhand (1H/2H; contact-in-front & coil per [S4], [S5]) ----
# One-handers meet the ball further in front (~0.59 m vs ~0.40 m) with a nearly
# straight arm (~164 deg); two-handers keep more bend. One band spans both.
BACKHAND_PHASES = {
    "preparation": {
        "metrics": [
            m("shoulder_turn", [70, 145], 0.35, ALL_VIEWS,
              "show your back", "shorter turn", 50),
            m("knee_flexion", [60, 158], 0.20, SIDE_DIAG,
              "stand taller", "bend your knees", 20),
        ]
    },
    "backswing": {
        "metrics": [
            m("elbow_angle", [105, 178], 0.10, ALL_VIEWS,
              "straighter arm back", "relax the arm", 40),
            m("hip_shoulder_sep", [10, 45], 0.10, ["front", "back"],
              "shoulders past hips", "less twist"),
        ]
    },
    "contact": {
        "metrics": [
            m("elbow_angle", [120, 178], 0.30, ALL_VIEWS,
              "extend through it", "soften the elbow", 45),
            m("contact_in_front", [0.35, 1.2], 0.35, SIDE,
              "hit it earlier", "let it come", 0.6),
        ]
    },
    "follow_through": {
        "metrics": [
            m("wrist_finish_height", [0.7, 1.9], 0.20, ALL_VIEWS,
              "finish higher", "relax the finish", 0.7),
        ]
    },
}

# ---- Serve (8-stage model [S1]; angles from meta-analysis [S2], [S6]) ----
# Elite figures: trophy knee flexion 64.5 +/- 9.7 deg (front) and 67.4 +/- 16.4
# (back), i.e. 113-115 interior; trophy trunk lean 25.0 +/- 7.1; at impact elbow
# flexion 30.1 +/- 15.9 (150 interior) and shoulder elevation 110.7 +/- 16.9,
# which puts the hand ~1.8 torso lengths above the hips.
# Servers start side-on, so shoulder turn and its timing are not scored.
SERVE_PHASES = {
    "preparation": {
        "metrics": [
            m("knee_flexion", [60, 140], 0.35, SIDE_DIAG,
              "stand taller", "load the legs", 30),
            m("trunk_tilt", [0, 40], 0.10, ALL_VIEWS,
              "tilt up more", "stay balanced", 20),
        ]
    },
    "backswing": {
        "metrics": [
            m("elbow_angle", [50, 115], 0.20, ALL_VIEWS,
              "open the elbow a bit", "bend the elbow more", 40),
        ]
    },
    "contact": {
        "metrics": [
            m("elbow_angle", [134, 180], 0.35, ALL_VIEWS,
              "reach up", "reach up", 45),
            m("contact_height", [1.6, 2.4], 0.30, ALL_VIEWS,
              "hit it higher", "don't overreach", 0.5),
        ]
    },
    "follow_through": {
        "metrics": [
            m("trunk_tilt", [0, 50], 0.10, ALL_VIEWS,
              "chest through", "stay balanced", 20),
        ]
    },
}

# ---- Volley (compact punch; firm arm, short backswing, contact in front) ----
VOLLEY_PHASES = {
    "preparation": {
        "metrics": [
            m("knee_flexion", [60, 160], 0.25, SIDE_DIAG,
              "stand taller", "bend your knees", 20),
            m("shoulder_turn", [15, 75], 0.20, SIDE,
              "turn the shoulders", "less turn", 40),
        ]
    },
    "contact": {
        "metrics": [
            m("elbow_angle", [105, 172], 0.30, ALL_VIEWS,
              "reach out more", "soften the elbow", 45),
            m("contact_in_front", [0.40, 1.2], 0.40, SIDE,
              "hit it earlier", "let it come", 0.6),
        ]
    },
    "follow_through": {
        "metrics": [
            m("wrist_finish_height", [0.3, 1.3], 0.10, ALL_VIEWS,
              "hold the finish", "shorter finish", 0.6),
        ]
    },
}

# Footwork is windowed, not per-shot (SPEC §7): continuous metrics per 10s
# window. Split step lands as the opponent strikes; base wider than the
# shoulders; quick economical recovery back to position ([S3] + USTA footwork).
FOOTWORK_WINDOW_METRICS = [
    m("split_step_rate", [0.5, 1.0], 0.35, ALL_VIEWS,
      "split step before every move",
      "split step before every move"),
    m("stance_width", [0.9, 1.6], 0.30, ALL_VIEWS,
      "wider base — feet outside the shoulders",
      "bring the feet in a touch"),
    m("recovery_steps", [2, 6], 0.35, ALL_VIEWS,
      "recover with quick shuffle steps",
      "calm the feet between balls"),
]

TIMING = {
    "forehand": {"prep_before_contact_ms": [600, 1200]},
    "backhand": {"prep_before_contact_ms": [600, 1200]},
    "serve": {},
    "volley": {"prep_before_contact_ms": [250, 700]},
}

WIDEN = {"beginner": 1.5, "intermediate": 1.0, "advanced": 0.75}


# Serve toss metrics measured at the bimanual divergence peak (left wrist
# height / left-right wrist gap, torso units). Hand-calibrated per tier —
# the generic WIDEN factors over-stretch these short bands, so they bypass
# scale_ranges.
SERVE_TOSS_BY_TIER = {
    "beginner": {"toss_height": [0.6, 2.0], "wrist_divergence": [0.2, 1.2]},
    "intermediate": {"toss_height": [0.7, 1.9], "wrist_divergence": [0.3, 1.1]},
    "advanced": {"toss_height": [0.8, 1.8], "wrist_divergence": [0.35, 1.0]},
}


# ---- Racquet metrics (SPEC 5a) ---------------------------------------------
# Scored only when the camera's racquet detector saw the racquet at contact.
# racquet_angle is the shaft against vertical: 0 = head straight up, 90 = level,
# 180 = head hanging down. Groundstrokes meet the ball with the shaft near level
# and the head slightly below or above the hand depending on ball height;
# volleys keep the head up; serves reach near vertical. Tier-independent.
LEVEL = ("racket head down", "racket head up")
RACQUET_BY_STROKE = {
    "forehand": {"contact": [m("racquet_angle", [55, 130], 0.15, ALL_VIEWS, *LEVEL, 35)]},
    "backhand": {"contact": [m("racquet_angle", [55, 130], 0.15, ALL_VIEWS, *LEVEL, 35)]},
    "volley": {"contact": [m("racquet_angle", [0, 95], 0.25, ALL_VIEWS, *LEVEL, 30)]},
    "serve": {
        "contact": [
            m("racquet_angle", [0, 40], 0.15, ALL_VIEWS,
              "racket up high", "racket head up", 30),
            m("racquet_height", [2.6, 3.9], 0.15, ALL_VIEWS,
              "stretch up", "don't overreach", 0.6),
        ],
    },
}


def build(stroke, phases):
    doc = {"stroke": stroke, "skill_levels": {}}
    for tier, widen in WIDEN.items():
        node = {
            "phases": scale_ranges(phases, widen),
            "timing": TIMING.get(stroke, {}),
        }
        if stroke == "serve":
            bands = SERVE_TOSS_BY_TIER[tier]
            node["phases"]["preparation"]["metrics"] += [
                m("toss_height", bands["toss_height"], 0.25, ALL_VIEWS,
                  "toss the ball higher — reach up on the release",
                  "toss slightly lower and in front"),
                m("wrist_divergence", bands["wrist_divergence"], 0.15,
                  ALL_VIEWS,
                  "separate the tossing arm from the racket arm earlier",
                  "keep the toss synchronized with the trophy position"),
            ]
        # Racquet metrics (tier-independent), appended after the tier scaling.
        for phase, metrics in RACQUET_BY_STROKE.get(stroke, {}).items():
            node["phases"].setdefault(phase, {"metrics": []})
            node["phases"][phase]["metrics"] += [dict(mm) for mm in metrics]
        doc["skill_levels"][tier] = node
    return doc


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    strokes = {
        "forehand": FOREHAND_PHASES,
        "backhand": BACKHAND_PHASES,
        "serve": SERVE_PHASES,
        "volley": VOLLEY_PHASES,
    }
    for stroke, phases in strokes.items():
        path = os.path.join(OUT_DIR, f"{stroke}.json")
        with open(path, "w") as f:
            json.dump(build(stroke, phases), f, indent=2)
        print(f"wrote {path}")

    footwork = {"stroke": "footwork", "window_seconds": 10, "skill_levels": {}}
    for tier, widen in WIDEN.items():
        footwork["skill_levels"][tier] = {
            "phases": scale_ranges({"window": {"metrics": FOOTWORK_WINDOW_METRICS}}, widen),
            "timing": {},
        }
    path = os.path.join(OUT_DIR, "footwork.json")
    with open(path, "w") as f:
        json.dump(footwork, f, indent=2)
    print(f"wrote {path}")


if __name__ == "__main__":
    main()
