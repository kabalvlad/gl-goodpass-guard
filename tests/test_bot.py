#!/usr/bin/env python3
"""Tests of hub/gpx-bot. No network: python3 tests/test_bot.py"""
import email
import http.server
import io
import importlib.util
import json
import os
import string
import sys
import tarfile
import tempfile
import threading
import unittest
from importlib.machinery import SourceFileLoader

sys.dont_write_bytecode = True
PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "hub", "gpx-bot")
spec = importlib.util.spec_from_loader("gpxbot", SourceFileLoader("gpxbot", PATH))
bot = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bot)
bot.log = lambda text: None
REAL_SNAPSHOT = bot.snapshot

NODE = "model=mt3000 role=primary protect=node gp=up lock1=off lock2=off ping=90 exit=5.5.5.5/GE wan=5.5.5.5/GE"
CLIENT = "model=mt3000 role=secondary protect=on gp=up lock1=on lock2=on ping=40 exit=5.5.5.5/GE wan=9.9.9.9/BY"


def snap(ts, client=CLIENT, client_on=True, node_on=True, node=NODE):
    lines = [x for x in ("n1\t%d\t1\t%s" % (ts, node) if node else "", "c1\t%d\t1\t%s" % (ts, client) if client else "") if x]
    return {"online": {"n1": node_on, "c1": client_on}, "status": bot.parse_status("\n".join(lines))}


class Alerts(unittest.TestCase):
    def setUp(self):
        self.now = 1000000
        self.mon, events = bot.evaluate({}, snap(self.now), 200, self.now)
        self.assertEqual(events, [])

    def look(self, after, **kw):
        """One look `after` seconds later, with a status polled just now"""
        self.now += after
        ts = kw.pop("ts", self.now)
        self.mon, events = bot.evaluate(self.mon, snap(ts, **kw), 200, self.now)
        self.quiet = [e[1:] for e in events if e[0] == "quiet"]
        return [e[:3] for e in events if e[0] != "quiet"]

    def look_until_alert(self, first=(), **kw):
        """A lasting problem: 4 polls a minute apart say nothing new, the 5th gives the result"""
        self.assertEqual(self.look(60, **kw), list(first))
        for _ in range(bot.POLLS_DEFAULT - 2):
            self.assertEqual(self.look(60, **kw), [])
        return self.look(60, **kw)

    def test_all_fine_is_silent(self):
        for _ in range(5):
            self.assertEqual(self.look(300), [])

    def test_offline_only_after_three_minutes_and_once(self):
        self.assertEqual(self.look(60, client_on=False), [])
        self.assertEqual(self.look(120, client_on=False), [])
        self.assertEqual(self.look(60, client_on=False), [("bad", "c1", "offline")])
        self.assertEqual(self.look(60, client_on=False), [])
        self.assertEqual(self.look(60), [("fixed", "c1", "offline")])

    def test_lock2_at_once(self):
        self.assertEqual(self.look(60, client=CLIENT.replace("lock2=on", "lock2=off")), [("bad", "c1", "lock2")])

    def test_public_ip_of_offline_router(self):
        text = "a\t1.1.1.1\t1000\t1000\nb\t2.2.2.2\t500\t1000\nc\t3.3.3.3\t0\t1000\nd\t4.4.4.4\t1\t10\nbroken"
        wan = bot.parse_wan(text, 1010)
        self.assertEqual(wan, {"a": ("1.1.1.1", "wan_ok"), "b": ("2.2.2.2", "wan_no"), "c": ("3.3.3.3", "wan_shut")})
        for code in ("ru", "en", "zh", "es"):
            s = {**snap(self.now, client_on=False), "wan": {"c1": wan["b"], "n1": wan["a"]}}
            out = bot.Lang(code).status(s, {}, self.now)
            self.assertIn("2.2.2.2", out)
            self.assertNotIn("1.1.1.1", out)  # online: nothing to explain

    def test_reports_in_every_language(self):
        text = "900\tc1\tback,lock2\treboot,lock_lost,newcode\ton:2\t90\tf.txt\nbroken\n1\told\tnogp\tgp_off\t-\t0\tf.txt"
        rows = bot.parse_reports(text)
        for code in ("ru", "en", "zh", "es"):
            self.assertEqual(bot.Lang(code).reports([], 1000), bot.TEXTS[code]["rep_none"])
            out = bot.Lang(code).reports(rows, 1000)
            self.assertIn(bot.TEXTS[code]["dg_lock_lost"], out)
            self.assertIn(bot.TEXTS[code]["gr_on"].format(a=2), out)
            self.assertNotIn("newcode", out)
        self.assertNotIn("<b>old</b>", bot.Lang("ru").reports(rows, 8 * 86400))

    def test_short_reboot_is_silent(self):
        self.look(60, client_on=False)
        self.look(60, client_on=False)
        self.assertEqual(self.look(60), [])
        self.assertEqual(self.quiet, [("c1", "offline", "", 120)], "but the journal has it")

    def test_problem_cut_off_by_offline_goes_to_the_journal(self):
        self.look(300, client=CLIENT.replace("lock1=on", "lock1=off"))
        self.assertEqual(self.look(60, client_on=False), [])
        self.assertEqual(self.quiet, [("c1", "lock1", "", 60)])

    def test_node_offline_is_reported(self):
        self.look(60, node_on=False)
        self.assertEqual(self.look(200, node_on=False), [("bad", "n1", "offline")])

    def test_dead_node_names_its_clients(self):
        self.look(60, node_on=False)
        self.now += 200
        _, events = bot.evaluate(self.mon, snap(self.now, node_on=False), 200, self.now)
        text = bot.Lang("ru").event(events[0], self.mon["nodes"])
        self.assertIn("нода <b>n1</b> недоступен", text)
        self.assertIn("Через неё выходят: c1", text)

    def test_no_internet_through_the_node_names_it(self):
        dead = CLIENT.replace("exit=5.5.5.5/GE", "exit=-")
        for _ in range(bot.POLLS_DEFAULT - 1):
            self.look(60, client=dead)
        self.now += 60
        _, events = bot.evaluate(self.mon, snap(self.now, client=dead), 200, self.now)
        self.assertIn("(нода n1)", bot.Lang("ru").event(events[0], self.mon["nodes"]))

    def test_updates_switched_on(self):
        self.assertEqual(self.look_until_alert(client=CLIENT + " noupdate=off"), [("bad", "c1", "updates")])
        self.assertEqual(self.look(300, client=CLIENT + " noupdate=on"), [("fixed", "c1", "updates")])

    def test_ping_limit_counts_the_whole_path(self):
        self.assertEqual(self.look(300, client=CLIENT + " tping=150"), [])
        self.assertEqual(self.look_until_alert(client=CLIENT + " tping=161"), [("bad", "c1", "ping")])

    def test_leak_at_once(self):
        self.assertEqual(self.look(300, client=CLIENT.replace("exit=5.5.5.5/GE", "exit=9.9.9.9/BY")), [("bad", "c1", "leak")])

    def test_foreign_exit_needs_five_polls(self):
        bad = CLIENT.replace("exit=5.5.5.5/GE", "exit=7.7.7.7/DE")
        self.assertEqual(self.look(60, client=bad), [])
        for _ in range(9):
            self.assertEqual(self.look(1, client=bad, ts=self.now), [], "same poll must not count twice")
            self.now -= 1
        for _ in range(3):
            self.assertEqual(self.look(60, client=bad), [])
        self.assertEqual(self.look(60, client=bad), [("bad", "c1", "exit")])
        self.assertEqual(self.look(300), [("fixed", "c1", "exit")])

    def test_exit_of_an_offline_node_is_still_known(self):
        for _ in range(bot.POLLS_DEFAULT + 1):
            self.assertNotIn(("bad", "c1", "exit"), self.look(60, node=None, node_on=False))

    def test_locks_at_once_goodpass_and_ping_later(self):
        self.assertEqual(self.look(300, client=CLIENT.replace("lock1=on", "lock1=off")), [("bad", "c1", "lock1")])
        slow = CLIENT.replace("ping=40", "ping=450")
        self.assertEqual(self.look_until_alert([("fixed", "c1", "lock1")], client=slow), [("bad", "c1", "ping")])
        down = CLIENT.replace("gp=up", "gp=down").replace("exit=5.5.5.5/GE", "exit=-")
        self.assertEqual(self.look_until_alert([("fixed", "c1", "ping")], client=down)[0], ("bad", "c1", "nogp"))

    def test_node_open_locks_are_normal(self):
        self.assertEqual(bot.router_problems(bot.parse_status("n1\t1\t1\t" + NODE)["n1"], {"n1": "5.5.5.5"}, 200), {})

    def test_stale_data_neither_breaks_nor_fixes(self):
        self.look(300, client=CLIENT.replace("lock1=on", "lock1=off"))
        old = self.now
        self.now += 2000
        self.mon, events = bot.evaluate(self.mon, snap(old), 200, self.now)
        self.assertEqual([e[:3] for e in events], [("bad", "", "stale")])
        self.assertIn("c1|lock1", self.mon["items"])

    def test_moved_to_another_node(self):
        two = snap(self.now + 300, client=CLIENT.replace("5.5.5.5", "6.6.6.6"))
        two["online"]["n2"] = True
        two["status"].update(bot.parse_status("n2\t%d\t1\t%s" % (self.now + 300, NODE.replace("5.5.5.5", "6.6.6.6"))))
        _, events = bot.evaluate(self.mon, two, 200, self.now + 300)
        self.assertEqual(events, [("moved", "c1", "", "n1", "n2")])

    def test_removed_router_is_forgotten(self):
        self.look(300, client=CLIENT.replace("lock1=on", "lock1=off"))
        s = snap(self.now + 300)
        del s["online"]["c1"]
        mon, events = bot.evaluate(self.mon, s, 200, self.now + 300)
        self.assertEqual(events, [])
        self.assertEqual(mon["items"], {})


class FakeApi:
    def __init__(self):
        self.sent, self.fail = [], None

    def __call__(self, method, http_wait=20, **params):
        if self.fail:
            raise bot.ApiError(self.fail)
        self.sent.append((method, params))
        return {}

    def send_file(self, chat, name, data, caption):
        self("file", chat=chat, name=name, data=data, caption=caption)


class People(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.api, self.now = FakeApi(), 1000
        self.file = os.path.join(self.dir.name, "state.json")
        self.b = self.make()
        bot.snapshot = lambda: snap(self.now)

    def make(self):
        b = bot.Bot(self.api, bot.Lang("ru"), self.file, bot.digest("owner-code") + " 5000")
        b.name = "mybot"
        return b

    def send(self, uid, text, chat="private"):
        self.api.sent = []
        self.b.on_message({"from": {"id": uid, "first_name": "U<%d>" % uid}, "chat": {"id": uid, "type": chat}, "text": text}, self.now)
        self.b.flush()
        return [(p["chat_id"], p["text"]) for m, p in self.api.sent if m == "sendMessage"]

    def invite(self):
        return self.send(1, "/invite")[0][1].split("start=")[1]

    def test_strangers_get_nothing(self):
        for text in ("/start", "/start guess", "/status", "/invite", "hello", ""):
            self.assertEqual(self.send(7, text), [])
        self.assertEqual(self.api.sent, [])

    def test_owner_link_once_and_not_after_expiry(self):
        self.now = 6000
        self.assertEqual(self.send(1, "/start owner-code"), [])
        self.now = 1000
        self.assertTrue(self.send(1, "/start owner-code"))
        self.assertEqual(self.send(2, "/start owner-code"), [])
        self.b = self.make()
        self.assertEqual(self.send(2, "/start owner-code"), [], "used link must stay used after a restart")
        self.assertEqual(self.b.admins(), ["1"])

    def test_invited_person_is_not_an_owner(self):
        self.send(1, "/start owner-code")
        code = self.invite()
        self.assertTrue(any("U&lt;2&gt;" in t for c, t in self.send(2, "/start " + code) if c == 1))
        self.assertEqual(self.send(3, "/start " + code), [])
        self.assertNotIn("start=", self.send(2, "/invite")[0][1])
        self.assertIn("c1", self.send(2, "/status")[0][1])

    def test_invite_expires(self):
        self.send(1, "/start owner-code")
        code = self.invite()
        self.now += bot.INVITE_TTL + 1
        self.assertEqual(self.send(2, "/start " + code), [])

    def test_groups_are_ignored(self):
        self.send(1, "/start owner-code")
        self.assertEqual(self.send(1, "/status", chat="group"), [])

    def press(self, uid, data):
        """Press a button in a message -> texts of the edited message and its buttons"""
        self.api.sent = []
        self.b.on_button({"id": "x", "from": {"id": uid}, "message": {"message_id": 5}, "data": data}, self.now)
        return [(p["text"], p.get("reply_markup")) for m, p in self.api.sent if m == "editMessageText"]

    def two_people(self):
        self.send(1, "/start owner-code")
        self.send(2, "/start " + self.invite())

    def test_only_owner_removes_people_and_is_asked_first(self):
        self.two_people()
        for data in ("del:1", "delyes:1", "ping:500"):
            self.assertEqual(self.press(2, data), [])
        self.assertIn("1", self.b.st["users"])
        self.assertIn("delyes:2", str(self.press(1, "del:2")))
        self.assertIn("2", self.b.st["users"])
        self.assertIn("Доступ убран", self.press(1, "delyes:2")[0][0])
        self.assertEqual(self.send(2, "/status"), [])
        self.assertEqual(self.press(2, "status"), [])

    def test_strangers_buttons_are_ignored(self):
        self.two_people()
        self.assertEqual(self.press(9, "status"), [])
        self.assertEqual(self.api.sent, [])

    def test_keyboard_buttons_work_like_commands(self):
        self.two_people()
        self.assertIn("c1", self.send(2, "📊 Состояние")[0][1])
        self.assertIn("start=", self.send(1, "➕ Пригласить")[0][1])
        self.assertNotIn("start=", self.send(2, "➕ Пригласить")[0][1])
        self.assertIn("c1", self.send(2, "📊 Status")[0][1], "label of another language")

    def test_owner_keyboard_differs(self):
        self.two_people()
        self.assertIn("Люди", str(self.b.keyboard("1")))
        self.assertNotIn("Люди", str(self.b.keyboard("2")))

    def test_old_users_get_the_keyboard_once(self):
        self.send(1, "/start owner-code")
        del self.b.st["users"]["1"]["kb"]
        self.api.sent = []
        for _ in range(2):
            self.b.greet_old_users()
            self.b.flush()
        self.assertEqual(len(self.api.sent), 1)
        self.assertIn("keyboard", self.api.sent[0][1]["reply_markup"])

    def test_journal_button(self):
        self.two_people()
        self.assertIn("ничего не случилось", self.send(2, "📜 Журнал")[0][1])
        start = self.now
        self.b.check(self.now)
        for step in range(5):  # 4 minutes without a tunnel
            self.now = start + 60 * (step + 1)
            bot.snapshot = lambda: snap(self.now, client_on=step == 4)
            self.b.check(self.now)
        text = self.send(2, "📜 Журнал")[-1][1]
        self.assertIn('<tg-time unix="%d"' % (start + 60), text)
        self.assertIn("<b>c1</b> снова в сети (не было 4 мин)", text)
        self.assertIn("4 мин (1 раз)", text)
        self.assertIn("7 дней", self.press(2, "log:7")[0][0])
        self.assertEqual(self.press(2, "log:999"), [])
        self.assertEqual(os.stat(self.b.journal.path).st_mode & 0o777, 0o600)

    def files(self):
        return [p for m, p in self.api.sent if m == "file"]

    def test_backup_button_sends_people_and_journal_without_the_token(self):
        self.two_people()
        self.b.journal.add([("fixed", "c1", "offline", "", 60)], self.now)
        self.send(2, "💾 Бэкап")
        self.assertEqual(self.files(), [], "only owners get it")
        self.send(1, "💾 Бэкап")
        sent = self.files()[0]
        self.assertEqual(sent["chat"], "1")
        self.assertIn("Бэкап сделан", sent["caption"])
        with tarfile.open(fileobj=io.BytesIO(sent["data"])) as tar:
            self.assertEqual(tar.getnames()[:2], ["state.json", "events.jsonl"])
            state = json.load(tar.extractfile("state.json"))
        self.assertEqual(sorted(state["users"]), ["1", "2"])
        self.assertNotIn("outbox", state)

    def test_nightly_backup_once_a_day_and_retry(self):
        self.send(1, "/start owner-code")
        day = bot.time.mktime((2026, 12, 24, 3, 50, 0, 0, 0, -1))
        self.api.sent = []
        self.b.nightly_backup(day)
        self.assertEqual(self.files(), [], "too early")
        self.api.fail = "URLError"
        self.b.nightly_backup(day + 660)
        self.api.fail = None
        self.b.flush()
        self.assertIn("Бэкап не сделан", self.api.sent[0][1]["text"])
        self.b.nightly_backup(day + 720)
        self.assertEqual(self.files(), [], "wait before the retry")
        for later in (1300, 1400, 40000):
            self.b.nightly_backup(day + later)
        self.assertEqual(len(self.files()), 1)
        self.b.nightly_backup(day + 86400 + 660)
        self.assertEqual(len(self.files()), 2)

    def test_silent_gpx_hub_is_reported_once(self):
        self.send(1, "/start owner-code")
        self.api.sent = []
        bot.snapshot = lambda: None
        for minute in range(30):
            self.b.check(self.now + 60 * minute)
        self.b.flush()
        self.assertEqual(len(self.api.sent), 1)

    def test_mute_ping_and_refresh_buttons(self):
        self.two_people()
        self.press(2, "mute:8")
        self.assertEqual(self.b.st["users"]["2"]["mute"], self.now + 8 * 3600)
        self.press(2, "mute:0")
        self.assertEqual(self.b.st["users"]["2"]["mute"], 0)
        self.press(1, "ping:300")
        self.assertEqual(self.b.st["limit"], 300)
        for bad in ("ping:1", "ping:x", "mute:-5", "mute:", "", "zzz"):
            self.assertEqual(self.press(1, bad), [])
        self.assertIn("c1", self.press(2, "status")[0][0])

    def test_leave_asks_first(self):
        self.two_people()
        self.send(2, "/leave")
        self.assertIn("2", self.b.st["users"])
        self.press(2, "leaveyes")
        self.assertNotIn("2", self.b.st["users"])

    def test_alert_goes_to_everybody_except_muted_and_survives_no_network(self):
        self.send(1, "/start owner-code")
        self.send(2, "/start " + self.invite())
        self.send(2, "/mute 5")
        self.b.check(self.now)
        self.now += 300
        bot.snapshot = lambda: snap(self.now, client=CLIENT.replace("lock2=on", "lock2=off"))
        self.b.check(self.now)
        self.now += 60
        self.b.check(self.now)
        self.api.sent, self.api.fail = [], "URLError"
        self.b.flush()
        self.api.fail = None
        self.b = self.make()
        self.b.flush()
        self.assertEqual([p["chat_id"] for _, p in self.api.sent], [1])
        self.assertIn("замок 2", self.api.sent[0][1]["text"])

    def test_state_file_is_private(self):
        self.send(1, "/start owner-code")
        self.assertEqual(os.stat(self.file).st_mode & 0o777, 0o600)

    def test_last_owner_cannot_leave(self):
        self.send(1, "/start owner-code")
        self.press(1, "leaveyes")
        self.assertEqual(self.b.admins(), ["1"])


class Snapshot(unittest.TestCase):
    def test_reads_fresh_files_only(self):
        with tempfile.TemporaryDirectory() as d:
            bot.HUB_DIR = d
            self.assertIsNone(REAL_SNAPSHOT())
            path = os.path.join(d, "online")
            with open(path, "w", encoding="utf-8") as f:
                f.write("c1\t2223\tonline\nport-2299\t2299\tonline\n")
            self.assertEqual(REAL_SNAPSHOT()["online"], {"c1": True})
            os.utime(path, (1, 1))
            self.assertIsNone(REAL_SNAPSHOT())


class RealHttp(unittest.TestCase):
    def test_file_upload(self):
        got = []

        class Telegram(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                got.append((self.path, self.headers["Content-Type"], self.rfile.read(int(self.headers["Content-Length"]))))
                self.send_response(200)
                self.end_headers()
                self.wfile.write(b'{"result": {}}')

            def log_message(self, *args):
                pass

        srv = http.server.HTTPServer(("127.0.0.1", 0), Telegram)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        self.addCleanup(srv.server_close)
        self.addCleanup(srv.shutdown)
        api = bot.Api("T")
        api._base = "http://127.0.0.1:%d/botT/" % srv.server_port
        api.send_file("1", "a.tar.gz", b"\x00\xffDATA", "Готово")
        path, ctype, body = got[0]
        self.assertTrue(path.endswith("/sendDocument"))
        mail = b"Content-Type: " + ctype.encode() + b"\r\n\r\n" + body
        parts = {p.get_param("name", header="content-disposition"): p.get_payload(decode=True)
                 for p in email.message_from_bytes(mail).get_payload()}
        self.assertEqual(parts["document"], b"\x00\xffDATA")
        self.assertEqual(parts["caption"].decode(), "Готово")

    """The real Api class against a local server that plays Telegram."""

    def test_message_in_answer_out(self):
        calls = []
        msg = {"from": {"id": 1, "first_name": "A"}, "chat": {"id": 1, "type": "private"}, "text": "/start owner-code"}

        class Telegram(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                method = self.path.rsplit("/", 1)[1]
                calls.append((method, body))
                bad = method == "setMyCommands"
                out = {"result": [{"update_id": 7, "message": msg}] if method == "getUpdates" else {}}
                self.send_response(429 if bad else 200)
                self.end_headers()
                self.wfile.write(json.dumps({"parameters": {"retry_after": 1}} if bad else out).encode())

            def log_message(self, *args):
                pass

        srv = http.server.HTTPServer(("127.0.0.1", 0), Telegram)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        self.addCleanup(srv.server_close)
        self.addCleanup(srv.shutdown)
        api = bot.Api("T")
        api._base = "http://127.0.0.1:%d/botT/" % srv.server_port
        with tempfile.TemporaryDirectory() as d:
            b = bot.Bot(api, bot.Lang("ru"), os.path.join(d, "s.json"), bot.digest("owner-code") + " 99999999999")
            b.updates()
            b.flush()
        self.assertEqual(b.st["offset"], 8)
        self.assertEqual(calls[0][1]["timeout"], bot.LONG_POLL)
        self.assertEqual([c[0] for c in calls].count("sendMessage"), 2)
        self.assertEqual(b.admins(), ["1"])


class JournalText(unittest.TestCase):
    NOW = 10000000

    def text(self, rows, items=None, days=1, code="ru"):
        return bot.Lang(code).journal(rows, items or {}, 0, days, self.NOW)

    def test_going_on_is_on_top_and_time_before_the_period_is_not_counted(self):
        items = {"c1|offline": {"since": self.NOW - 5 * 86400, "sent": True}, "c2|ping": {"since": 1, "sent": False}}
        text = self.text([[self.NOW - 100, "c2", "lock1", "", "", 600]], items)
        self.assertIn("c1</b> — 24 ч 0 мин (1 раз)", text)
        self.assertLess(text.index("до сих пор"), text.index("замок 1 был открыт"))
        self.assertNotIn("высокий пинг", text)

    def test_lost_tunnel_is_shown_before_the_alert(self):
        text = self.text([], {"c1|offline": {"since": self.NOW - 60, "sent": False}})
        self.assertIn("<b>c1</b> связь пропала, 1 мин (до сих пор)", text)

    def test_many_events_fit_in_one_message(self):
        rows = [[self.NOW - i, "very-long-router-name-%d" % (i % 20), "offline", "", "", 60] for i in range(500)]
        for code in bot.TEXTS:
            text = self.text(rows, days=30, code=code)
            self.assertEqual(len(bot.split_text(text)), 1)
            self.assertLessEqual(text.count("<tg-time") + text.count("<b>"), 100)
        self.assertIn("ещё 960", self.text(rows))

    def test_coming_back_is_a_line_of_its_own(self):
        text = self.text([[self.NOW - 100, "n1", "offline", "", "", 660], [self.NOW - 50, "c1", "lock1", "", "", 300]])
        back = 'unix="%d" format="dt">' % (self.NOW - 100)
        self.assertRegex(text, "🟢 <tg-time " + back + ".*<b>n1</b> снова в сети \\(не было 11 мин\\)")
        self.assertRegex(text, '🔴 <tg-time unix="%d".*<b>n1</b> связь пропала' % (self.NOW - 760))
        self.assertIn("замок 1 был открыт — исправлено (5 мин)", text)
        self.assertLess(text.index("снова в сети"), text.index("связь пропала"), "newest first")

    def test_start_before_the_period_leaves_only_the_return(self):
        text = self.text([[self.NOW - 100, "n1", "offline", "", "", 2 * 86400]])
        self.assertIn("снова в сети", text)
        self.assertNotIn("связь пропала", text)

    def test_problem_cut_off_by_offline_is_not_called_fixed(self):
        with tempfile.TemporaryDirectory() as d:
            j = bot.Journal(os.path.join(d, "e.jsonl"))
            j.add([("quiet", "c1", "lock1", "", 600), ("quiet", "c1", "offline", "", 120)], self.NOW)
            text = self.text(j.read())
        self.assertIn("замок 1 был открыт", text)
        self.assertNotIn("исправлено", text)
        self.assertIn("снова в сети", text)

    def test_who_is_online_now_is_on_top(self):
        text = bot.Lang("ru").journal([], {}, 0, 1, self.NOW, {"n1": True, "c1": False, "c<2": True})
        self.assertIn("🟢 Сейчас в сети: n1, c&lt;2\n🔴 Не в сети: c1\n", text)

    def test_file_survives_a_broken_line_and_is_trimmed(self):
        with tempfile.TemporaryDirectory() as d:
            j = bot.Journal(os.path.join(d, "e.jsonl"))
            j.add([("fixed", "c1", "offline", "", 60), ("bad", "c1", "ping", 300, 250)], 100)
            with open(j.path, "a", encoding="utf-8") as f:
                f.write('[5, "c1"\n')
            j.add([("moved", "c1", "", "n1", "n2")], bot.LOG_KEEP + 200)
            self.assertEqual([r[2] for r in j.read()], ["offline", "moved"])
            j.trim(bot.LOG_KEEP + 200)
            self.assertEqual([r[2] for r in j.read()], ["moved"])

    def test_every_kind_has_a_text(self):
        kinds = ("offline", "nogp", "lock1", "lock2", "leak", "exit", "noexit", "ping", "noanswer", "stale", "updates", "moved")
        for code in bot.TEXTS:
            for kind in kinds:
                row = [100, "c1", kind, "A", "B", 60]
                self.assertTrue(bot.Lang(code).journal_start(row))
                self.assertTrue(kind == "moved" or bot.Lang(code).journal_end(row))


class Texts(unittest.TestCase):
    def test_same_keys_and_fields_in_all_languages(self):
        def fields(s):
            return sorted({f for _, f, _, _ in string.Formatter().parse(s) if f})
        for code, texts in bot.TEXTS.items():
            self.assertEqual({k: fields(v) for k, v in texts.items()}, {k: fields(v) for k, v in bot.TEXTS["ru"].items()}, code)

    def test_every_event_renders(self):
        for code in bot.TEXTS:
            lang = bot.Lang(code)
            for kind in ("offline", "nogp", "lock1", "lock2", "leak", "exit", "noexit", "ping", "noanswer", "stale", "updates"):
                self.assertTrue(lang.event(("bad", "c1", kind, "300", 200), {}))
                self.assertTrue(lang.event(("fixed", "c1", kind, "300", 4000), {}))
            self.assertTrue(lang.event(("moved", "c1", "", "n1", "n2"), {}))

    def test_status_names_each_lock_and_updates(self):
        client = CLIENT.replace("lock2=on", "lock2=off") + " noupdate=on tping=98"
        s = snap(1000, client=client, node=NODE + " noupdate=off")
        node, router = bot.Lang("ru").status(s, {"n1": "5.5.5.5"}, 1000).split("\n\n")[1:3]
        self.assertIn("Замок 1 ✅ · Замок 2 ❌", router)
        self.assertIn("Обновления: ❌ выключены", router)
        self.assertIn("Выход: 5.5.5.5 GE (нода n1)", router)
        self.assertIn("Пинг до роутера: 40 мс\nПинг через ноду: 138 мс (VPS → роутер → нода → интернет)\n", router)
        self.assertIn("Пинг до роутера: 90 мс", node)
        self.assertNotIn("через ноду", node)
        self.assertIn("Обновления: ✅ включены", node)
        self.assertNotIn("Замок", node)

    def test_error_text_has_no_token(self):
        with self.assertRaises(bot.ApiError) as e:
            api = bot.Api("SECRET")
            api._base = "http://127.0.0.1:1/botSECRET/"
            api("getMe", http_wait=2)
        self.assertNotIn("SECRET", str(e.exception))

    def test_long_text_is_split(self):
        parts = bot.split_text("\n".join(["x" * 100] * 100))
        self.assertTrue(all(len(p) <= bot.MAX_TEXT for p in parts))
        self.assertEqual("\n".join(parts).count("x"), 10000)


if __name__ == "__main__":
    unittest.main()
