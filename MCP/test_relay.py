import unittest
from relay import Relay

class RelayTests(unittest.TestCase):
    def setUp(self):
        self.r = Relay()
        self.sid = "12345678-1234-1234-1234-123456789012"
    def test_disconnected(self):
        self.assertFalse(self.r.submit("status")["ok"])
    def test_read_only(self):
        self.assertTrue(self.r.connect(self.sid, False)["ok"])
        self.assertFalse(self.r.submit("write_file")["ok"])
        self.assertFalse(self.r.submit("build")["ok"])
        self.assertFalse(self.r.submit("shell")["ok"])
    def test_delivery_once_and_result(self):
        self.r.connect(self.sid, True)
        j = self.r.submit("build")["ticket"]
        self.assertFalse(self.r.submit("status")["ok"])
        self.assertFalse(self.r.poll("wrong")["ok"])
        self.assertEqual(self.r.poll(self.sid)["job"]["id"], j)
        self.assertIsNone(self.r.poll(self.sid)["job"])
        self.assertFalse(self.r.result(self.sid, "wrong", {})["ok"])
        self.assertTrue(self.r.result(self.sid, j, {"ok": True})["ok"])
        self.assertEqual(self.r.get_result(j)["result"], {"ok": True})
    def test_other_session(self):
        self.r.connect(self.sid, True)
        self.assertFalse(self.r.connect("87654321-1234-1234-1234-123456789012", True)["ok"])
    def test_expiry(self):
        self.r.connect(self.sid, True)
        j = self.r.submit("status")["ticket"]
        self.r.last_seen -= 30
        self.assertFalse(self.r.get_result(j)["ok"])
        self.assertFalse(self.r.submit("status")["ok"])
if __name__ == "__main__":
    unittest.main()
