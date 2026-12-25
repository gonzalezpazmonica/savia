"""mask_inert_args: solo se enmascara texto que ninguna parte de la orden puede ejecutar."""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "scripts", "lib"))
from mask_inert_args import mask  # noqa: E402


class Mask(unittest.TestCase):
    def test_search_pattern_is_masked(self):
        self.assertEqual(mask('grep -rn "a|rm -rf" .'), "grep -rn _ .")

    def test_unquoted_words_stay(self):
        self.assertEqual(mask("grep -rn foo src"), "grep -rn foo src")

    def test_executed_or_stored_text_stays(self):
        for cmd in ('echo "a; rm -rf x" | sh', 'echo "a; b" > f', 'echo "a;b" | tee f',
                    'exec >f; echo "a;b"', '{ echo "a;b"; } | sh', 'x=1; grep "a;b" f',
                    'grep "a;b" <(ls)', 'echo "a;b" |\nsh', 'echo "a;b" | # nota\n\nsh', 'echo "a;b" |&\n sh',
                    '{exec,} >f; echo "a;b"', '> f echo "a;b"', '3>f echo "a;b" >&3', 'echo "a;b" 1<>f',
                    'a[0]=1; grep "a;b" f','echo $\'a\' "b;c"', 'grep "a;b',
                    "echo 'a;b'; [ -v 'z[_]' ]", "echo 'a;b'; test -v 'z[_]'", "echo 'a;b'; wait -p v",
                    "echo 'a;b'; : {z[_]}>/dev/null", "printf {-v,x} 'a;b'", "rg {--pre,sh} 'a;b'",
                    "rg --pr? 'a;b'", "printf 'x%n' PATH 'a;b'", 'echo "a;b"; sh -c "$_"',
                    'echo "a;b"; sh -c "${!x}"', 'echo "a;b" $((_))', 'echo "a;b" `true`',
                    'echo "a;b"; sh -c "$\\\n_"'):
            with self.subTest(cmd=cmd):
                self.assertEqual(mask(cmd), cmd)


if __name__ == "__main__":
    unittest.main()
