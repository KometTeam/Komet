import subprocess
import tempfile
import unittest
from pathlib import Path


class CallVoiceDSPTest(unittest.TestCase):
    def test_native_call_voice_effects(self):
        source = Path(__file__).resolve().with_name("call_voice_dsp_test.c")
        with tempfile.TemporaryDirectory() as directory:
            binary = Path(directory) / "call_voice_dsp_test"
            subprocess.run(
                ["cc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-pedantic",
                 str(source), "-lm", "-o", str(binary)],
                check=True,
            )
            subprocess.run([str(binary)], check=True)


if __name__ == "__main__":
    unittest.main()
