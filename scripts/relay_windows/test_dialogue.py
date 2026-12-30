import unittest

if __package__:
    from .dialogue import match_card, messages, should_answer
else:
    from dialogue import match_card, messages, should_answer


class DialogueTests(unittest.TestCase):
    def test_questions_without_punctuation(self):
        for text in (
            "How would you design a rate limiter.",
            "So, could you walk me through your resume",
            "Write a Python function that returns the first repeated number in a list.",
            "I would love to hear your thoughts on this.",
            "Can you give me a brief introduction",
            "What happens if two requests arrive at exactly the same time",
            "Which is better for my application",
            "好的，那你为什么用哈希表",
            "请你简单介绍一下自己",
            "如果流量暴增，我们应该如何处理",
            "请用 Python 实现一个限流器。",
        ):
            with self.subTest(text=text):
                self.assertTrue(should_answer(text))

    def test_follow_ups_require_context(self):
        for text in (
            "Assume each user can send at most one hundred requests per minute.",
            "Time complexity.", "Why", "Edge cases", "Tell me more",
            "假设每个用户每分钟只能发一百次请求。", "空间复杂度呢", "再展开一点",
        ):
            with self.subTest(text=text):
                self.assertFalse(should_answer(text))
                self.assertTrue(should_answer(text, has_question=True))

    def test_statements_and_incomplete_speech(self):
        for text in (
            "", "Okay, thanks.", "Can you hear me?", "Take your time.", "How would you",
            "When I joined, we had no tests.", "What we do here is mostly review.",
            "We discussed how to handle the outage.", "I would use Redis for this.",
            "I would use a hash table, which is faster.", "The demo is on Friday.",
            "When the queue fills, I retry later.", "I scan the list, then return its length.",
            "我们也不知道为什么", "我会先看看现在有多少用户", "时间复杂度是 O(n)。",
            "明白了，谢谢。", "是的，我会使用哈希表。",
        ):
            with self.subTest(text=text):
                self.assertFalse(should_answer(text, has_question=True))

    def test_rate_card_and_spoken_variants(self):
        for text in (
            "How would you design a rate limiter?",
            "Okay, so, how would you design a rate limit her.",
            "Can you please design a distributed rate-limiter?",
            "Design a rate limit or.", "How do you build a rate limiter",
        ):
            with self.subTest(text=text):
                card = match_card(text)
                self.assertEqual(card["id"], "rate")
                self.assertIn("token bucket", card["answer"])
        self.assertEqual(match_card("What's a rate limiter?")["id"], "rate-limiting")
        self.assertEqual(match_card("Design a R A G system.")["id"], "rag-design")

    def test_card_requires_unqualified_match(self):
        for text in (
            "Design a rate limiter without Redis",
            "I would design a rate limiter", "什么是 rate limiter？", "Why?",
        ):
            self.assertIsNone(match_card(text))

    def test_model_context_and_bounds(self):
        history = [
            {"text": "Design a rate limiter", "answer": "Use Redis."},
            {"text": "Assume 100 requests per minute."},
        ]
        system, user = messages("What about concurrent requests?", history, "zh")
        self.assertEqual(system["role"], "system")
        self.assertIn("Simplified Chinese", system["content"])
        self.assertEqual(user["role"], "user")
        self.assertLess(user["content"].index("Redis"), user["content"].index("100 requests"))
        self.assertTrue(user["content"].endswith("What about concurrent requests?"))
        system, user = messages("Why?", [{"text": "x"*5000, "answer": "y"*5000}]*50, "en")
        self.assertIn("English", system["content"])
        self.assertLess(len(user["content"]), 5500)
        self.assertTrue(user["content"].endswith("Why?"))


if __name__ == "__main__":
    unittest.main()
