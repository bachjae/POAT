"""End-to-end validation of the engine math on synthetic 3D swings.

  - each swing is found once, from every camera side
  - clean swings score high and draw no live cue
  - poor swings draw the right cue (late contact, small turn)
  - strokes are told apart when the player hasn't said which one is coming

Run: python3 validate_engine.py
"""
import json
import os

import engine_math as em
import synthetic_swings as sw

REF_DIR = os.path.join(os.path.dirname(__file__), "..", "assets", "reference")


VOLLEY_THRESHOLD = 3.5
# Below this the live coach stays quiet (lib/core/coach/shot_coach.dart).
MIN_CONF = 0.3


def load_ref(stroke, tier="intermediate"):
    with open(os.path.join(REF_DIR, f"{stroke}.json")) as f:
        return json.load(f)["skill_levels"][tier]


def run_pipeline(frames, allowed=()):
    """Image-space frames -> normalized stream -> shots with scores."""
    norm = []
    views = {}
    for f in frames:
        n = em.normalize_frame(f["kp"])
        if n is None:
            continue
        norm.append({"t": f["t"], "kp": n["kp"]})
        views[n["view"]] = views.get(n["view"], 0) + 1
    view = max(views, key=views.get)
    # A volley's hand moves slower than a full swing's.
    base = VOLLEY_THRESHOLD if tuple(allowed) == ("volley",) else 6.0
    shots = em.detect_shots(norm, base_threshold=base)
    results = []
    for shot in shots:
        stroke, conf = em.classify_shot(norm, shot, allowed)
        phases = em.segment_phases(norm, shot, stroke)
        measured = em.measure_metrics(norm, phases)
        results.append({"stroke": stroke, "shot": shot, "phases": phases,
                        "measured": measured, "view": view, "conf": conf,
                        "frames": norm})
    return results, view


STROKES = ["forehand", "backhand", "serve", "volley"]
VIEWS = ["side", "diagonal", "front", "back", "side_left"]
SWINGS = [(1.0, 1, 0.0), (1.0, 2, 0.01), (0.85, 3, 0.01), (0.4, 4, 0.01),
          (1.0, 5, 0.02), (0.6, 6, 0.015)]


def main():
    failures = []

    # What the player is practising is known: every swing must be found,
    # scored sensibly and corrected for the right reason.
    for stroke in STROKES:
        ref = load_ref(stroke)
        for view in VIEWS:
            for quality, seed, noise in SWINGS:
                tag = f"{stroke}/{view}/q{quality}/s{seed}/n{noise}"
                frames = sw.make(stroke, view=view, seed=seed, noise=noise,
                                 quality=quality)
                results, _ = run_pipeline(frames, (stroke,))
                if len(results) != 1:
                    failures.append(f"{tag}: {len(results)} shots detected")
                    continue
                r = results[0]
                scored = em.score_shot(r["measured"], ref, r["view"])
                live = [d for d in scored["deviations"] if d["severity"] >= 0.3]
                names = [f"{d['id']}:{d['direction']}" for d in live]
                if quality >= 1.0 and (scored["score"] < 85 or live):
                    failures.append(f"{tag}: clean swing scored "
                                    f"{scored['score']:.0f}, cues {names}")
                # A volley's faults only show from the side.
                hidden = stroke == "volley" and not view.startswith("side")
                if quality <= 0.4 and not live and not hidden:
                    failures.append(f"{tag}: poor swing drew no cue")
                if quality <= 0.4 and view.startswith("side"):
                    if scored["score"] > 82:
                        failures.append(f"{tag}: poor swing scored {scored['score']:.0f}")
                    if stroke != "serve" and "contact_in_front:low" not in names:
                        failures.append(f"{tag}: late contact missed, cues {names}")
                if quality <= 0.4 and stroke in ("forehand", "backhand") \
                        and "shoulder_turn:low" not in names:
                    failures.append(f"{tag}: small turn missed, cues {names}")
                conf = em.racquet_confidence(r["frames"], r["shot"])
                if conf < 0.4:
                    failures.append(f"{tag}: real swing confidence {conf:.2f} < 0.4")

    # Any stroke may come next: the label has to be worked out.
    total, correct, wrong_sure = 0, 0, []
    for stroke in STROKES:
        for view in VIEWS:
            for quality, seed, noise in SWINGS:
                results, _ = run_pipeline(sw.make(stroke, view=view, seed=seed,
                                                  noise=noise, quality=quality))
                if not results:
                    continue
                total += 1
                r = results[0]
                if r["stroke"] == stroke:
                    correct += 1
                elif r["conf"] >= MIN_CONF:
                    wrong_sure.append(f"{stroke}/{view}/q{quality} -> "
                                      f"{r['stroke']} {r['conf']:.2f}")
    acc = 100.0 * correct / total
    print(f"classification: {correct}/{total} = {acc:.1f}%")
    print("confidently wrong:", wrong_sure or "none")
    if acc < 92.0:
        failures.append(f"classification accuracy {acc:.1f}% < 92%")

    # view bucket sanity
    for view, expect in [("side", "side"), ("diagonal", "diagonal"),
                         ("front", "front"), ("back", "back")]:
        _, det = run_pipeline(sw.make("forehand", view=view, seed=9))
        if not det.startswith(expect):
            failures.append(f"view {view}: classified {det}")

    if failures:
        print(f"\n{len(failures)} FAILURES:")
        for f in failures:
            print(" -", f)
        raise SystemExit(1)
    print("all checks passed")


if __name__ == "__main__":
    main()
