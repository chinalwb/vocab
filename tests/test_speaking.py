"""口语 (speaking.md, 用户 2026-12-01): a whole talk, group TALK, numbered on its own like a 文章.

TALK, not SPEAKING: so's site.json already has its own group with that key."""
import importlib.util
import json
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("vocab_build", ROOT / "build.py")
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)

SAMPLE = """# t

## 目录

1. [A talk](#o-talk)

---

<a id="o-talk"></a>
## A talk

- 日期:2026-12-01

**题目:**

一段发言。

**改好的稿子:**

1. Today, I'm going to talk about caffeine.
   今天我要讲一讲咖啡因。
"""


class SpeakingTests(unittest.TestCase):
    def test_a_talk_is_a_whole_piece_without_a_number(self):
        [e] = build.build_entries(SAMPLE, whole="TALK")
        self.assertEqual(e["level"], "TALK")
        self.assertIsNone(e["no"])
        self.assertEqual(e["gloss"], "一段发言。")

    def test_a_whole_piece_cannot_sit_in_vocabulary_md(self):
        stray = SAMPLE.replace("- 日期:2026-12-01", "- 日期:2026-12-01\n- 类型:文章")
        with self.assertRaises(SystemExit):
            build.build_entries(stray)

    def test_a_talk_carries_no_mistake_tags(self):
        with self.assertRaises(SystemExit):
            build.build_entries(SAMPLE + "\n- ❌ [结构] **x** —— y。\n", whole="TALK")

    def test_the_key_leaves_so_its_own_speaking_group(self):
        own = {g["key"] for g in json.loads((ROOT / "users/so/site.json").read_text(encoding="utf-8"))["groups"]}
        self.assertNotIn("TALK", own)
        self.assertFalse(own & set(build.GROUP_ORDER))

    def test_taobao_talk_matches_its_sentence_entries(self):
        """改好的稿子（一） reuses each sentence entry's corrected sentence word for word."""
        talk = build.build_entries((ROOT / "users/taobao/speaking.md").read_text(encoding="utf-8"), whole="TALK")
        notes = {e["anchor"]: e for e in build.build_entries((ROOT / "users/taobao/vocabulary.md").read_text(encoding="utf-8"))}
        plain = lambda s: s.replace("**", "").replace("*", "").strip()
        for t in talk:
            said = {plain(x["en"]) for x in build.quiz_examples(t["blocks"])}
            links = re.findall(r"\]\(#(s-[a-z0-9-]+)\)", json.dumps(t["blocks"], ensure_ascii=False))
            self.assertTrue(links, t["anchor"])
            for a in links:
                first = plain(build.quiz_examples(notes[a]["blocks"])[0]["en"])
                self.assertIn(first, said, f"{a} is not word for word in {t['anchor']}")


if __name__ == "__main__":
    unittest.main()
