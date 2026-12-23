"""Builds the three coach phrase banks -> assets/phrases/{maya,coach_k,doc}.json.

Live lines (cues, praise) are at most four words so they land while the player
still feels the swing. Constraints enforced here are re-checked by
test/phrase_banks_test.dart.

Run: python3 build_phrase_banks.py
"""
import json
import os

OUT_DIR = os.path.join(os.path.dirname(__file__), "..", "assets", "phrases")

# Live cues, spoken right after contact: 2-4 words that say what to DO on the
# next ball. Same wording for every coach; the coaches differ in how they
# praise and in their system lines.
STEMS = {
    ("shoulder_turn", "low"): [
        "Turn earlier", "Turn the shoulders", "Show your back", "Bigger turn"],
    ("shoulder_turn", "high"): [
        "Shorter turn", "Compact takeback", "Smaller backswing", "Turn less"],
    # knee_flexion is the interior angle: LOW = knees very bent, HIGH = legs
    # nearly straight.
    ("knee_flexion", "low"): [
        "Stand taller", "Less squat", "Lighter legs", "Up a little"],
    ("knee_flexion", "high"): [
        "Bend your knees", "Get lower", "Load the legs", "Sit into it"],
    ("trunk_tilt", "low"): [
        "Lean into it", "Chest forward", "Tilt up more", "Lead with chest"],
    ("trunk_tilt", "high"): [
        "Stay balanced", "Stay upright", "Chest up", "Hold your posture"],
    ("elbow_angle", "low"): [
        "Reach out more", "Longer arm", "Extend through it", "Give it space"],
    ("elbow_angle", "high"): [
        "Soften the elbow", "Relax the arm", "Slight elbow bend", "Loose arm"],
    ("hip_shoulder_sep", "low"): [
        "Shoulders past hips", "Coil more", "Twist and load", "Wind it up"],
    ("hip_shoulder_sep", "high"): [
        "Less twist", "Ease the coil", "Smoother turn", "Turn together"],
    ("contact_in_front", "low"): [
        "Hit it earlier", "Out in front", "Meet it sooner", "Contact further forward"],
    ("contact_in_front", "high"): [
        "Let it come", "Wait for it", "Don't reach forward", "A touch later"],
    ("contact_height", "low"): [
        "Reach up", "Hit it higher", "Full stretch", "Top of the toss"],
    ("contact_height", "high"): [
        "Lower contact", "Don't overreach", "Hit it lower", "Lower toss"],
    ("wrist_finish_height", "low"): [
        "Finish higher", "Over the shoulder", "Swing all through", "Full finish"],
    ("wrist_finish_height", "high"): [
        "Shorter finish", "Relax the finish", "Softer finish", "Less follow-through"],
    ("prep_before_contact_ms", "low"): [
        "Racket back sooner", "Prepare earlier", "Turn before bounce", "Get ready sooner"],
    ("prep_before_contact_ms", "high"): [
        "Smoother tempo", "Don't freeze early", "One smooth motion", "Keep it flowing"],
    ("toss_height", "low"): [
        "Toss it higher", "Higher toss", "Lift the toss", "Reach and release"],
    ("toss_height", "high"): [
        "Lower toss", "Calmer toss", "Toss it lower", "Smaller toss"],
    ("wrist_divergence", "low"): [
        "Toss arm up", "Hold that arm up", "Point at the ball", "Keep arm high"],
    ("wrist_divergence", "high"): [
        "Arms up together", "Both arms rise", "Sync the arms", "Racket up sooner"],
    ("split_step_rate", "low"): [
        "Split step", "Hop as they hit", "Bounce, then go", "Land ready"],
    ("split_step_rate", "high"): [
        "Quieter feet", "One split step", "Calm the feet", "Save the hop"],
    ("stance_width", "low"): [
        "Wider base", "Feet apart", "Widen your stance", "Spread the feet"],
    ("stance_width", "high"): [
        "Narrower stance", "Feet in a touch", "Tighter base", "Closer feet"],
    ("recovery_steps", "low"): [
        "Recover to middle", "Quick feet back", "Shuffle home", "Move after hitting"],
    ("recovery_steps", "high"): [
        "Smoother recovery", "Fewer steps", "Calm steps back", "Easy recovery"],
    # racquet_angle: 0 = tip straight up, 90 = level, 180 = tip down.
    ("racquet_angle", "low"): [
        "Level the racket", "Lower the racket head", "Racket head down", "Flatten the racket"],
    ("racquet_angle", "high"): [
        "Racket head up", "Lift the racket head", "Don't drop the head", "Firm wrist"],
    ("racquet_height", "low"): [
        "Racket up high", "Stretch up", "Full reach", "Hit at the top"],
    ("racquet_height", "high"): [
        "Lower contact", "Don't overreach", "Ease the reach", "Stay balanced"],
}

PERSONALITIES = {
    "maya": {
        "name": "Maya",
        "tagline": "encouraging",
        "style": "Encouraging, warm, celebrates real progress with specific praise, never fake.",
        "preview": "Hey, I'm Maya. Let's find your best tennis.",
        "pitch": 1.15,
        "rate": 0.95,
        "good": ["Good, again", "Yes, that's it", "Lovely, again", "Beautiful", "That's the one"],
        "better": ["Better", "Getting closer", "Nice change", "Nearly there"],
        "fixed": ["You've got it", "That's fixed", "Love it, that stuck", "Three in a row"],
        "system:see_you": [
            "I can see you",
            "got you, looking great",
            "there you are, ready when you are",
            "perfect spot, I see everything",
        ],
        "system:lost_you": [
            "I lost you — step back into frame",
            "where'd you go? step back in",
            "come back into view for me",
            "I can't see you, shift back",
        ],
        "system:paused": [
            "Paused — step back in when ready",
            "take your time, we're paused",
            "paused, breathe a moment",
            "we'll pick it up when you're back",
        ],
        "system:session_start": [
            "let's get to work",
            "okay, show me what you've got",
            "here we go, have fun with it",
            "fresh session, fresh swings",
        ],
        "system:session_end": [
            "great session, let's look at it",
            "done — be proud of that work",
            "that's a wrap, nice effort",
            "session complete, come see your numbers",
        ],
        "system:stroke_transition": [
            "great work! now {stroke}.",
            "{stroke} next — you have got this.",
            "switching to {stroke}, stay focused.",
        ],
        "checkin:up": [
            "quick check — averaging {avg} and climbing",
            "you're at {avg} now, trending up",
            "{avg} average and rising, love the work",
            "averaging {avg}, and it's getting better",
        ],
        "checkin:down": [
            "averaging {avg} — let's reset and breathe",
            "{avg} right now, fresh start this ball",
            "at {avg}, dipping a little — refocus",
            "{avg} average, shake it off, next one",
        ],
        "checkin:steady": [
            "holding steady at {avg}, nice and solid",
            "{avg} average, consistent work out there",
            "steady at {avg}, keep the rhythm",
            "you're sitting at {avg}, dependable stuff",
        ],
    },
    "coach_k": {
        "name": "Coach K",
        "tagline": "direct",
        "style": "Direct, terse, imperative, zero fluff. Says what to fix and moves on.",
        "preview": "Coach K. We fix things here.",
        "pitch": 0.9,
        "rate": 1.0,
        "good": ["Good, again", "That's it", "Same again", "Right", "Keep that"],
        "better": ["Better", "Closer", "More of that", "Getting there"],
        "fixed": ["Fixed", "That's locked in", "Done, next thing", "Three in a row"],
        "system:see_you": [
            "I can see you",
            "in frame, let's work",
            "got you, begin",
            "visible, start hitting",
        ],
        "system:lost_you": [
            "I lost you — step back into frame",
            "out of frame, fix it",
            "can't coach what I can't see",
            "step back in, now",
        ],
        "system:paused": [
            "Paused — step back in when ready",
            "paused, return when serious",
            "on hold, your call",
            "paused, clock's still running",
        ],
        "system:session_start": [
            "work begins now",
            "session on, no warm-up excuses",
            "begin, full attention",
            "go time",
        ],
        "system:session_end": [
            "session over, review the numbers",
            "done, the data doesn't lie",
            "that's time, debrief now",
            "wrap it, summary's ready",
        ],
        "system:stroke_transition": [
            "switch to {stroke}.",
            "next: {stroke}.",
            "{stroke} now, move.",
        ],
        "checkin:up": [
            "check: {avg} average, climbing, more",
            "{avg} and rising, earn the rest",
            "at {avg}, trend's up, push on",
            "averaging {avg}, up — don't coast",
        ],
        "checkin:down": [
            "{avg} average, slipping — tighten up",
            "at {avg}, trend's down, fix it",
            "averaging {avg} and fading, refocus now",
            "{avg}, dropping — back to basics",
        ],
        "checkin:steady": [
            "{avg} average, flat — raise it",
            "holding {avg}, now push past it",
            "steady at {avg}, next level now",
            "at {avg}, stable — demand more",
        ],
    },
    "doc": {
        "name": "Doc",
        "tagline": "analytical",
        "style": "Analytical, precise, briefly explains the mechanism behind each cue.",
        "preview": "I'm Doc. We'll work on the why.",
        "pitch": 1.0,
        "rate": 0.9,
        "good": ["Good, again", "Correct", "In range", "Good shape", "That's the pattern"],
        "better": ["Better", "Improving", "Closer to range", "Good adjustment"],
        "fixed": ["That's consistent now", "Pattern learned", "Three in range", "That's stable"],
        "system:see_you": [
            "I can see you",
            "full skeleton visible, proceed",
            "tracking established",
            "good position, all joints visible",
        ],
        "system:lost_you": [
            "I lost you — step back into frame",
            "tracking dropped, step back in",
            "no pose data, reposition please",
            "you've left my field of view",
        ],
        "system:paused": [
            "Paused — step back in when ready",
            "analysis paused, resume when ready",
            "on pause, data retained",
            "paused, your session is safe",
        ],
        "system:session_start": [
            "beginning analysis",
            "data collection started, swing naturally",
            "measuring from here on",
            "session live, be yourself",
        ],
        "system:session_end": [
            "analysis complete, results ready",
            "session closed, summary computed",
            "done, the numbers are in",
            "ending capture, review awaits",
        ],
        "system:stroke_transition": [
            "{stroke} phase starting.",
            "transitioning to {stroke}.",
            "beginning {stroke} analysis.",
        ],
        "checkin:up": [
            "status: averaging {avg}, positive trend",
            "{avg} mean score, improving curve",
            "average {avg} and ascending, efficient work",
            "at {avg}, trajectory is upward",
        ],
        "checkin:down": [
            "averaging {avg}, slight decline — recalibrate",
            "mean {avg}, trending down, simplify",
            "{avg} average, fatigue pattern perhaps — breathe",
            "at {avg}, regressing — reset fundamentals",
        ],
        "checkin:steady": [
            "averaging {avg}, stable variance, good baseline",
            "mean score {avg}, holding steady",
            "{avg} average, consistent output, sustainable",
            "steady {avg}, the pattern is repeatable",
        ],
    },
}


SLOTS = ["good", "better", "fixed", "system:see_you", "system:lost_you",
         "system:paused", "system:session_start", "system:session_end",
         "system:stroke_transition", "checkin:up", "checkin:down",
         "checkin:steady"]
MAX_LIVE_WORDS = 4


def build_bank(pid, p):
    phrases = {f"cue:{metric}:{direction}": stems
               for (metric, direction), stems in STEMS.items()}
    for slot in SLOTS:
        phrases[slot] = p[slot]
    return {
        "id": pid,
        "name": p["name"],
        "tagline": p["tagline"],
        "style": p["style"],
        "preview": p["preview"],
        "pitch": p["pitch"],
        "rate": p["rate"],
        "phrases": phrases,
    }


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    for pid, p in PERSONALITIES.items():
        bank = build_bank(pid, p)
        for slot, variants in bank["phrases"].items():
            live = slot.startswith("cue:") or slot in ("good", "better", "fixed")
            for v in variants:
                assert len(v.split()) <= (MAX_LIVE_WORDS if live else 8), f"{pid}/{slot}: '{v}' too long"
                assert not any(ch.isdigit() for ch in v), f"{pid}/{slot}: digit in '{v}'"
            if slot.startswith("cue:"):
                assert len(set(variants)) >= 4, f"{pid}/{slot}: only {len(variants)}"
        path = os.path.join(OUT_DIR, f"{pid}.json")
        with open(path, "w") as f:
            json.dump(bank, f, indent=2, ensure_ascii=False)
            f.write("\n")
        print(f"wrote {path} ({len(bank['phrases'])} slots)")


if __name__ == "__main__":
    main()
