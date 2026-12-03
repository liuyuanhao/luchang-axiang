"""Exercise the shipped matcher with synthetic camera and microphone audio."""
from array import array
import json
import math
from pathlib import Path
import random
import subprocess
import sys
import tempfile


def run(matcher):
    rate = 8000
    rng = random.Random(27)
    dry = array("f")
    for _ in range(700):
        frequency = rng.uniform(130, 900)
        amplitude = rng.uniform(0.02, 0.6)
        dry.extend(amplitude * math.sin(2 * math.pi * frequency * j / rate) for j in range(160))
    silence = array("f", [0]) * (rate * 5)
    with tempfile.TemporaryDirectory() as scratch:
        ref = Path(scratch, "recording.raw")
        phone = Path(scratch, "phone.raw")
        ref.write_bytes(dry.tobytes())
        for label, audio, offset in (
            ("camera started first", silence + dry, 5.0),
            ("camera recorded a later verse", dry[rate * 7 : rate * 12], -7.0),
            ("no common audio", silence, None),
            ("less than a second of evidence", dry[: rate // 2], None),
        ):
            phone.write_bytes(audio.tobytes())
            result = json.loads(subprocess.check_output([matcher, phone, ref]))
            if offset is None:
                assert not result["reliable"], (label, result)
            else:
                assert result["reliable"] and abs(result["offset"] - offset) <= 0.021, (label, result)
            print(label, result)


if __name__ == "__main__":
    run(sys.argv[1])
