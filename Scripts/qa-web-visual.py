#!/usr/bin/env python3
"""Browser acceptance of the built Backforth SPA, using only synthetic fixture data.

Requires Python Playwright and local Chromium. No production network, credentials,
or Matrix homeserver. Runs against a production bundle with loopback endpoints.
"""
import argparse
from datetime import datetime, timezone
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import subprocess
import threading
from urllib.parse import urlparse

from playwright.sync_api import sync_playwright, expect

OWN = "00000000-0000-4000-8000-000000000001"
PEER = "00000000-0000-4000-8000-000000000002"
CHAT = "00000000-0000-4000-8000-000000000101"
USER = {"userID": OWN, "displayName": "Артём Волков", "contact": "+12025550123", "phone": "+12025550123", "method": "phone"}
LONG_WORD = "ОченьДлиннаяСтрокаБезПробелов" * 10
HELLO = "Привет! Уже посмотрела новую концепцию Backforth?"
READY = "Да, выглядит отлично. Давай проверим на телефоне."
FAILED = "Проверка повторной отправки"
CHATS = [
    ("Алина Морозова", READY, 3, 2),
    ("Команда Backforth", "Илья: Завтра проверим сборку", 12, 5),
    ("Максим Петров", "Спасибо! Тогда до встречи", 0, 2),
    ("Друзья · планы на выходные", "Кто с нами?", 128, 7),
    ("Очень длинное название группового чата для проверки переноса текста", LONG_WORD, 1, 17),
    ("Заметки", None, 0, 1),
]


def timestamp(hour=12, minute=0):
    return f"2026-12-28T{hour:02}:{minute:02}:00Z"


def chat_id(index):
    return f"00000000-0000-4000-8000-{101 + index:012}"


def make_chats():
    return [{
        "id": chat_id(index), "title": title, "lastMessagePreview": preview,
        "lastActivity": timestamp(12, 30 - index * 4), "unreadCount": unread,
        "typingParticipants": [], "participantNames": [title, USER["displayName"]],
        "participantCount": count,
    } for index, (title, preview, unread, count) in enumerate(CHATS)]


def make_message(index, text, *, own=False, status="read", chat=CHAT, message_id=None, created=None):
    mid = message_id or f"00000000-0000-4000-8000-{201 + index:012}"
    return {
        "id": mid, "messageID": mid, "chatID": chat,
        "authorID": OWN if own else PEER,
        "authorName": USER["displayName"] if own else "Алина Морозова",
        "kind": "text", "text": text, "mediaID": None, "mediaURL": None,
        "status": status, "createdAt": created or timestamp(11, index * 3),
        "editedAt": None, "deletedAt": None,
    }


class FixtureBackend:
    def __init__(self, origin):
        self.origin = origin
        self.authenticated = False
        self.chats = make_chats()
        self.messages = [
            make_message(0, HELLO),
            make_message(1, READY, own=True),
            make_message(2, "Перенос длинного сообщения — важная часть доступности:"),
            make_message(3, LONG_WORD),
            make_message(4, "Проверим, что всё работает на маленьких экранах. ✨"),
            make_message(5, "Окей, я уже открываю браузер.", own=True, status="delivered"),
            make_message(6, "Супер!"),
        ]
        self.contacts = [{
            "id": "fixture-contact", "userID": PEER, "displayName": CHATS[0][0],
            "phone": "+12025550124", "createdAt": timestamp(), "directChatID": CHAT,
        }]
        self.sent = []
        self.failed_ids = set()
        self.unknown = []
        self.external_blocked = []
        self.socket_errors = []
        self.websocket = None
        self.fail_matrix_once = False
        self.matrix_enabled = False
        self.chat_requests = 0

    def respond(self, route, value, status=200):
        route.fulfill(status=status, content_type="application/json", body=json.dumps(value, ensure_ascii=False))

    def http(self, route):
        request = route.request
        parsed = urlparse(request.url)
        if f"{parsed.scheme}://{parsed.netloc}" != self.origin:
            self.external_blocked.append(parsed.netloc)
            route.abort("blockedbyclient")
            return
        if not parsed.path.startswith("/api/"):
            route.continue_()
            return
        path = parsed.path.removeprefix("/api")
        method = request.method
        if path == "/auth/me":
            return self.respond(route, USER if self.authenticated else {"message": "Unauthorized"}, 200 if self.authenticated else 401)
        if path == "/auth/telegram/pairing":
            return self.respond(route, {"botUsername": "fixture_only", "telegramStartUrl": "https://example.invalid/fixture", "expiresIn": 300})
        if path == "/auth/request":
            return self.respond(route, {"status": "code_sent", "delivery": "mock", "expiresIn": 300, "resendAfterSeconds": 60})
        if path == "/auth/verify":
            if (request.post_data_json or {}).get("code") != "654321":
                return self.respond(route, {"message": "Invalid code"}, 400)
            self.authenticated = True
            return self.respond(route, {"userID": OWN, "displayName": USER["displayName"], "phone": USER["phone"]})
        if path == "/auth/logout":
            self.authenticated = False
            return self.respond(route, {"ok": True})
        if path in ("/auth/refresh", "/admin/me", "/admin/refresh"):
            return self.respond(route, {"message": "Unauthorized"}, 401)
        if path == "/matrix/config":
            if self.fail_matrix_once:
                self.fail_matrix_once = False
                return self.respond(route, {"message": "Fixture temporary error"}, 503)
            if self.matrix_enabled:
                return self.respond(route, {
                    "homeserverURL": "https://matrix.fixture.invalid",
                    "issuerURL": "https://oidc.fixture.invalid",
                    "serverName": "matrix.fixture.invalid",
                    "webClientID": "fixture-demo",
                    "expectedUserID": f"@u_{OWN.replace('-', '')}:matrix.fixture.invalid",
                })
            # Explicitly opt in to the existing legacy UI fixture only.
            # This does not alter Matrix trust policies in the application.
            return self.respond(route, {"message": "Matrix disabled in fixture"}, 404)
        if path == "/push/vapid-public-key":
            return self.respond(route, {"configured": False, "publicKey": None})
        if path == "/push/status":
            return self.respond(route, {"webPush": {"configured": False, "activeSubscriptionCount": 0}, "iosPush": {"configured": False, "activeDeviceCount": 0}})
        if path == "/chats" and method == "GET":
            self.chat_requests += 1
            return self.respond(route, self.chats)
        if path == "/contacts" and method == "GET":
            return self.respond(route, self.contacts)
        match = re.fullmatch(r"/chats/([^/]+)/messages", path)
        if match:
            cid = match.group(1)
            if method == "GET":
                return self.respond(route, [m for m in self.messages if m["chatID"] == cid])
            if method == "POST":
                data = request.post_data_json or {}
                key, text = data.get("messageID"), data.get("text")
                if text == FAILED and key not in self.failed_ids:
                    self.failed_ids.add(key)
                    self.sent.append((key, text))
                    return self.respond(route, {"message": "Проверочный отказ"}, 503)
                message = self.persist(cid, key, text)
                return self.respond(route, message)
        match = re.fullmatch(r"/chats/([^/]+)/messages/([^/]+)", path)
        if match and method in ("PATCH", "DELETE"):
            selected = next((m for m in self.messages if m["chatID"] == match.group(1) and m["id"] == match.group(2)), None)
            if selected:
                if method == "PATCH":
                    selected["text"] = (request.post_data_json or {}).get("text")
                    selected["editedAt"] = datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")
                else:
                    selected["text"] = "Сообщение удалено"
                    selected["deletedAt"] = datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")
                return self.respond(route, selected)
            return self.respond(route, {"message": "Not found"}, 404)
        if re.fullmatch(r"/chats/[^/]+/messages/[^/]+/read", path):
            return self.respond(route, {"ok": True})
        if re.fullmatch(r"/chats/[^/]+/typing", path):
            return self.respond(route, {"typingParticipants": [], "userID": OWN, "isTyping": False, "chatID": CHAT})
        self.unknown.append(f"{method} {path}")
        return self.respond(route, {"message": "Unhandled fixture route"}, 404)

    def persist(self, cid, key, text):
        self.sent.append((key, text))
        existing = next((m for m in self.messages if m["messageID"] == key), None)
        if existing:
            return existing
        message = make_message(0, text, own=True, status="sent", chat=cid, message_id=key,
                               created=datetime.now(timezone.utc).isoformat().replace("+00:00", "Z"))
        self.messages.append(message)
        for chat in self.chats:
            if chat["id"] == cid:
                chat.update(lastMessagePreview=text, lastActivity=message["createdAt"])
        return message

    def ws(self, socket):
        parsed = urlparse(socket.url)
        if parsed.netloc != urlparse(self.origin).netloc or parsed.path != "/realtime":
            self.socket_errors.append(f"Blocked non-fixture websocket: {parsed.netloc}{parsed.path}")
            socket.close(code=1008, reason="Fixture only")
            return
        self.websocket = socket

        def receive(raw):
            try:
                frame = json.loads(raw)
                if frame["event"] != "message.send":
                    return
                data = frame["data"]
                key, text, cid = data["clientMessageId"], data.get("text"), data["chatID"]
                if text == FAILED and key not in self.failed_ids:
                    self.failed_ids.add(key)
                    self.sent.append((key, text))
                    socket.send(json.dumps({"event": "message.failed", "data": {"chatID": cid, "clientMessageId": key, "reason": "Проверочный отказ"}}, ensure_ascii=False))
                    return
                message = self.persist(cid, key, text)
                socket.send(json.dumps({"event": "message.send.ack", "data": {"chatID": cid, "clientMessageId": key, "message": message}}, ensure_ascii=False))
            except Exception as error:
                self.socket_errors.append(str(error))

        socket.on_message(receive)
        socket.send(json.dumps({"event": "connection.ready", "data": {"userID": OWN}}))


class StaticSPA(SimpleHTTPRequestHandler):
    def log_message(self, *_):
        return

    def do_GET(self):
        if self.path.startswith("/api/"):
            self.send_error(503, "Fixture intercept required")
            return
        path = Path(self.translate_path(self.path))
        if not path.exists() and "." not in Path(urlparse(self.path).path).name:
            self.path = "/index.html"
        super().do_GET()


# Measure effective solid-background contrast on sampled rendered text.
# Alpha backgrounds are composited through ancestors; gradients/images are
# reported as approximations rather than claiming exhaustive WCAG compliance.
CONTRAST_JS = r"""(element) => {
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = 1;
  const ctx = canvas.getContext('2d', {willReadFrequently:true});
  function rgba(color) {
    ctx.clearRect(0,0,1,1); ctx.fillStyle = 'transparent';
    ctx.fillStyle = color; ctx.fillRect(0,0,1,1);
    return Array.from(ctx.getImageData(0,0,1,1).data).map(x=>x/255);
  }
  const over = (a,b) => {
    const alpha = a[3] + b[3]*(1-a[3]);
    if (!alpha) return [0,0,0,0];
    return [...[0,1,2].map(i=>(a[i]*a[3]+b[i]*b[3]*(1-a[3]))/alpha),alpha];
  };
  const chain=[]; for(let p=element;p;p=p.parentElement) chain.unshift(p);
  let bg=[1,1,1,1], approximate=false;
  for(const p of chain) {
    const style = getComputedStyle(p);
    bg=over(rgba(style.backgroundColor),bg);
    if (style.backgroundImage!=='none'||Number(style.opacity)!==1) approximate=true;
  }
  const style=getComputedStyle(element), fg=over(rgba(style.color),bg);
  function lum(c) {return [0,1,2].reduce((s,i)=>s+[.2126,.7152,.0722][i]*(c[i]<=.04045?c[i]/12.92:Math.pow((c[i]+.055)/1.055,2.4)),0)}
  const l=[lum(bg),lum(fg)].sort((a,b)=>b-a);
  const size=parseFloat(style.fontSize), weight=parseInt(style.fontWeight);
  return {ratio:Math.round((l[0]+.05)/(l[1]+.05)*100)/100,
    minimum:size>=24||(size>=18.66&&weight>=700)?3:4.5,
    approximate, color:style.color,background:bg.map(x=>Math.round(x*255)),
    size,weight};
}"""


def check_viewport(page, stage, findings, captures):
    measurements = page.evaluate("""() => ({
      width:innerWidth,height:innerHeight,
      documentWidth:document.documentElement.scrollWidth, bodyWidth:document.body.scrollWidth,
      offscreenControls:[...document.querySelectorAll('button,input,textarea,a[href]')]
        .filter(e=>e.getClientRects().length && getComputedStyle(e).visibility==='visible')
        .map(e=>({name:e.getAttribute('aria-label')||e.innerText||e.placeholder||e.tagName, rect:e.getBoundingClientRect()}))
        .filter(({rect:r})=>r.width>0&&r.height>0&&r.bottom>0&&r.top<innerHeight&&(r.x < -2||r.right>innerWidth+2))
        .map(({name,rect:r})=>({name:name.slice(0,80),left:Math.round(r.x),right:Math.round(r.right)}))
    })""")
    captures[stage] = measurements
    if max(measurements["documentWidth"], measurements["bodyWidth"]) > measurements["width"] + 2:
        findings.append(f"{stage}: horizontal document overflow")
    if measurements["offscreenControls"]:
        findings.append(f"{stage}: horizontally clipped interactive control(s): {measurements['offscreenControls']}")


def sample_contrast(locator, name, findings, result):
    if not locator.count() or not locator.first.is_visible():
        return
    rating = locator.first.evaluate(CONTRAST_JS)
    result[name] = rating
    if rating["ratio"] < rating["minimum"] and not rating["approximate"]:
        findings.append(f"Low contrast {name}: {rating['ratio']}:1 < {rating['minimum']}:1")


def screenshot(page, root, filename):
    path = root / (filename + ".png")
    page.screenshot(path=str(path), animations="disabled", caret="hide")
    return str(path)


def visible_button(page, name):
    return page.get_by_role("button", name=name).filter(visible=True).first


def login(page, backend, screenshot_root, prefix, findings, measurements, samples):
    page.goto(backend.origin, wait_until="domcontentloaded")
    phone = page.get_by_label(re.compile("Телефон", re.I)).first
    expect(phone).to_be_visible(timeout=15000)
    check_viewport(page, "login", findings, measurements)
    screenshot(page, screenshot_root, prefix + "-login")
    theme_control = page.get_by_role("combobox", name=re.compile("^Тема$", re.I)).first
    if theme_control.count() and theme_control.is_visible():
        system_theme = page.evaluate("document.documentElement.dataset.theme")
        chosen = "dark" if system_theme == "light" else "light"
        theme_control.select_option(chosen)
        expect(page.locator("html")).to_have_attribute("data-theme", chosen)
        page.reload(wait_until="domcontentloaded")
        expect(phone).to_be_visible()
        expect(theme_control).to_have_value(chosen)
        expect(page.locator("html")).to_have_attribute("data-theme", chosen)
        theme_control.select_option("system")
        expect(page.locator("html")).to_have_attribute("data-theme", system_theme)
        measurements["theme_toggle"] = {"override": chosen, "persisted": True, "system_restored": True}
    # Tab focus should be visible on a keyboard-reachable field.
    phone.evaluate("(e)=>e.blur()")
    page.wait_for_timeout(180)
    previous = phone.evaluate("(e)=>getComputedStyle(e).outlineStyle+'|'+getComputedStyle(e).boxShadow+'|'+getComputedStyle(e).borderColor")
    phone.focus()
    page.keyboard.press("Tab")
    page.keyboard.press("Shift+Tab")
    # Keyboard transitions may animate focus styling; wait for the next paint.
    page.wait_for_timeout(180)
    assert phone.evaluate("(e)=>document.activeElement===e"), "Phone field not keyboard reachable"
    current = phone.evaluate("(e)=>getComputedStyle(e).outlineStyle+'|'+getComputedStyle(e).boxShadow+'|'+getComputedStyle(e).borderColor")
    if previous == current:
        findings.append("Login phone input did not show distinct keyboard focus styling")
    sample_contrast(phone, "login phone input", findings, samples)
    sample_contrast(page.locator("label").filter(has_text=re.compile("Телефон", re.I)), "login phone label", findings, samples)
    phone.fill(USER["phone"])
    phone.press("Tab")
    request = visible_button(page, re.compile("Получить код|Отправить код", re.I))
    expect(request).to_be_enabled()
    request.click()
    code = page.get_by_label(re.compile("^Код|Код подтверждения", re.I)).first
    expect(code).to_be_visible()
    code.fill("111111")
    visible_button(page, re.compile("^Войти|^Продолжить|^Подтвердить", re.I)).click()
    expect(page.get_by_text(re.compile("Неверный код|Неверный код подтверждения|Invalid code", re.I)).first).to_be_visible()
    screenshot(page, screenshot_root, prefix + "-login-error")
    code.fill("654321")
    visible_button(page, re.compile("^Войти|^Продолжить|^Подтвердить", re.I)).click()
    expect(page).to_have_url(re.compile(r"/messenger(?:\?|$)"), timeout=15000)
    assert backend.authenticated, "synthetic login did not authenticate"


def chat_flow(page, backend, root, prefix, width, findings, measurements, samples, *, full=False):
    search = page.get_by_role("textbox", name=re.compile("Поиск", re.I)).first
    expect(search).to_be_visible(timeout=15000)
    expect(page.get_by_role("button", name=re.compile(CHATS[0][0])).first).to_be_visible(timeout=15000)
    check_viewport(page, "chat-list", findings, measurements)
    screenshot(page, root, prefix + "-chat-list")
    sample_contrast(page.get_by_text(CHATS[0][0], exact=True), "chat title", findings, samples)
    sample_contrast(page.get_by_text(READY, exact=True), "chat preview", findings, samples)
    search.fill("Максим")
    expect(page.get_by_role("button", name=re.compile("Максим Петров")).first).to_be_visible()
    expect(page.get_by_role("button", name=re.compile(CHATS[0][0])).first).to_have_count(0)
    search.fill("")
    contacts = visible_button(page, re.compile("^Контакты$", re.I))
    contacts.click()
    expect(page.get_by_text(CHATS[0][0], exact=True).first).to_be_visible()
    visible_button(page, re.compile("^Чаты$", re.I)).click()
    page.get_by_role("button", name=re.compile(CHATS[0][0])).first.click()
    composer = page.get_by_role("textbox", name=re.compile("^Сообщение$|Напишите сообщение", re.I)).first
    expect(composer).to_be_visible(timeout=10000)
    expect(page.get_by_text("Супер!", exact=True)).to_be_visible()
    check_viewport(page, "chat", findings, measurements)
    screenshot(page, root, prefix + "-chat")
    sample_contrast(page.get_by_text(READY, exact=True).last, "outgoing message", findings, samples)
    sample_contrast(page.get_by_text("Супер!", exact=True), "incoming message", findings, samples)
    sample_contrast(page.locator("header h2").last, "conversation heading", findings, samples)
    sample_contrast(composer, "composer", findings, samples)
    long_message = page.get_by_text(LONG_WORD, exact=True).last
    if long_message.count():
        overflow = long_message.evaluate("(e)=>e.scrollWidth>e.clientWidth+2")
        if overflow:
            findings.append("Long unbroken message overflows its own text box")
    if full:
        # A real composer keyboard interaction, not direct Zustand mutation.
        composer.fill("Первая строка")
        composer.press("End")
        composer.press("Shift+Enter")
        composer.press_sequentially("Вторая строка")
        assert "\n" in composer.input_value(), "Shift+Enter failed to preserve newline"
        assert not backend.sent, "Shift+Enter sent the message"
        composer.press("Enter")
        expect(page.get_by_text(re.compile(r"Первая строка\s+Вторая строка")).last).to_be_visible()
        expect(composer).to_have_value("")
        composer.fill(FAILED)
        visible_button(page, re.compile("^Отправить$", re.I)).click()
        expect(page.get_by_text("Проверочный отказ", exact=True).first).to_be_visible(timeout=10000)
        screenshot(page, root, prefix + "-send-error")
        # The retry action must reuse the first idempotency key.
        visible_button(page, re.compile("Повторить", re.I)).click()
        expect(page.get_by_text(FAILED, exact=True).last).to_be_visible()
        expect(page.get_by_text("Проверочный отказ", exact=True)).to_have_count(0)
        retries = [key for key, text in backend.sent if text == FAILED]
        assert len(retries) == 2 and retries[0] == retries[1], "retry did not reuse original message key"
        expect(page.get_by_text(FAILED, exact=True).last).to_be_visible()
        screenshot(page, root, prefix + "-send-retried")
        history = page.locator('[aria-label="История сообщений"]')
        def actions_for(text):
            return history.get_by_text(text, exact=True).locator("..").get_by_role("button", name=re.compile("Действия с сообщением", re.I))
        action = actions_for(FAILED)
        action.click()
        expect(action).to_have_attribute("aria-expanded", "true")
        page.keyboard.press("Escape")
        expect(action).to_have_attribute("aria-expanded", "false")
        expect(action).to_be_focused()
        action.click()
        visible_button(page, re.compile("^Изменить$", re.I)).click()
        editor = page.get_by_label(re.compile("Изменить текст сообщения", re.I)).first
        expect(editor).to_be_focused()
        editor.fill("Исправленный вариант")
        visible_button(page, re.compile("^Сохранить$", re.I)).click()
        expect(history.get_by_text("Исправленный вариант", exact=True)).to_be_visible()
        assert any(m["id"] == retries[-1] and m["text"] == "Исправленный вариант" for m in backend.messages), "message edit wasn't persisted"
        actions_for("Исправленный вариант").click()
        visible_button(page, re.compile("^Удалить$", re.I)).click()
        # Some designs present a separate accessible confirmation step.
        confirmation = page.get_by_role("dialog")
        if confirmation.count() and confirmation.first.is_visible():
            confirmation.get_by_role("button", name=re.compile("^Удалить$", re.I)).click()
        expect(history.get_by_text("Сообщение удалено", exact=True).last).to_be_visible()
        assert any(m["id"] == retries[-1] and m["deletedAt"] for m in backend.messages), "message delete wasn't persisted"
    if width < 768:
        visible_button(page, re.compile("Назад|К чатам|Вернуться к чатам", re.I)).click()
        expect(search).to_be_visible()
        expect(composer).not_to_be_visible()
        check_viewport(page, "back-to-list", findings, measurements)
    # At desktop, profile/menu access must not steal the conversation state.
    else:
        expect(search).to_be_visible()
        expect(composer).to_be_visible()


def protected_flow(page, backend, root, prefix, findings, measurements, samples):
    backend.matrix_enabled = True
    backend.fail_matrix_once = True
    # Reuse the same authenticated-entry route, but do not contact a real
    # Matrix homeserver or attempt to unlock keys.
    login(page, backend, root, prefix, findings, measurements, samples)
    expect(page.get_by_role("alert").filter(has_text=re.compile("настройки защищённой|настройки переписки|защищённой переписки", re.I)).first).to_be_visible()
    assert backend.chat_requests == 0 and backend.websocket is None, "failed Matrix config opened legacy chat"
    check_viewport(page, "matrix-check-error", findings, measurements)
    screenshot(page, root, prefix + "-matrix-check-error")
    visible_button(page, re.compile("Повторить", re.I)).click()
    expect(page.get_by_role("heading", name=re.compile("Защищ[её]нная переписка|Защищ[её]нный вход|Открыть переписку", re.I)).first).to_be_visible(timeout=15000)
    expect(page.get_by_label(re.compile("Пароль локального хранилища|Пароль устройства", re.I)).first).to_be_visible()
    assert backend.chat_requests == 0 and backend.websocket is None, "locked Matrix screen opened legacy chat"
    check_viewport(page, "matrix-locked", findings, measurements)
    screenshot(page, root, prefix + "-matrix-locked")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--port", type=int, default=43817)
    parser.add_argument("--chromium", default=os.getenv("CHROMIUM_PATH"), help="Optional local Chromium binary (default: Playwright-managed Chromium)")
    parser.add_argument("--widths", type=int, nargs="+", default=[320, 390, 768, 1440])
    parser.add_argument("--schemes", nargs="+", choices=["dark", "light"], default=["dark", "light"])
    parser.add_argument("--skip-build", action="store_true", help="Use an existing dist built with this exact fixture port/endpoints")
    parser.add_argument("--report-only", action="store_true", help="Collect screenshots/diagnostics despite baseline defects")
    parser.add_argument("--require-themes", action="store_true", help="Require distinct computed system light/dark themes")
    parser.add_argument("--protected-only", action="store_true", help="Test failed Matrix config and locked entry (no network/key operations)")
    args = parser.parse_args()
    repo = args.repo.resolve()
    out = args.out.resolve()
    if out == repo or repo in out.parents:
        parser.error("--out must be outside the repository")
    out.mkdir(parents=True, exist_ok=True)
    origin = f"http://127.0.0.1:{args.port}"
    web = repo / "web"
    if not args.skip_build:
        # All API/WS URLs are pinned to inert isolated loopback endpoints,
        # regardless of project defaults, .env, or browser behavior.
        env = {**os.environ, "VITE_API_BASE_URL": "/api", "VITE_WEBSOCKET_URL": f"ws://127.0.0.1:{args.port}/realtime",
               "VITE_DEV_PROXY_TARGET": "http://127.0.0.1:1", "VITE_TELEGRAM_BOT_USERNAME": "fixture_only"}
        subprocess.run(["npm", "run", "build"], cwd=web, env=env, check=True)
    server = ThreadingHTTPServer(("127.0.0.1", args.port), partial(StaticSPA, directory=str(web / "dist")))
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    report = {"commit": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=repo, text=True).strip(), "synthetic_only": True,
              "note": "Legacy synthetic browser fixture; not a Matrix cryptographic or physical iOS test.", "cases": []}
    try:
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch(executable_path=args.chromium, headless=True, args=["--no-sandbox", "--disable-dev-shm-usage", "--no-proxy-server"])
            for scheme in args.schemes:
                for width in args.widths:
                    height = 900 if width >= 768 else 844
                    prefix = f"{width}-{scheme}" + ("-protected" if args.protected_only else "")
                    backend = FixtureBackend(origin)
                    context = browser.new_context(viewport={"width": width, "height": height}, color_scheme=scheme, reduced_motion="reduce", service_workers="block", locale="ru-RU")
                    context.route("**/*", backend.http)
                    context.route_web_socket("**/*", backend.ws)
                    page = context.new_page()
                    page.set_default_timeout(7000)
                    findings, measurements, samples, errors = [], {}, {}, []
                    page.on("pageerror", lambda error: errors.append(str(error)))
                    try:
                        if args.protected_only:
                            protected_flow(page, backend, out, prefix, findings, measurements, samples)
                        else:
                            login(page, backend, out, prefix, findings, measurements, samples)
                            chat_flow(page, backend, out, prefix, width, findings, measurements, samples, full=(width in (390, 1440) and scheme == "dark"))
                    except Exception as error:
                        findings.append(f"Functional failure: {error}")
                        screenshot(page, out, prefix + "-failure")
                    theme = page.evaluate("""() => ({
                      colorScheme:getComputedStyle(document.documentElement).colorScheme,
                      resolvedTheme:document.documentElement.dataset.theme??null,
                      background:getComputedStyle(document.body).backgroundColor,
                      foreground:getComputedStyle(document.body).color
                    })""")
                    case = {"width": width, "preference": scheme, "theme": theme, "findings": findings,
                            "metrics": measurements, "contrast": samples, "page_errors": errors,
                            "unknown_routes": backend.unknown, "external_blocked": sorted(set(backend.external_blocked)), "socket_errors": backend.socket_errors}
                    context.close()
                    if errors or backend.unknown or backend.socket_errors or backend.external_blocked:
                        findings.append("Unexpected errors or blocked/unhandled fixture routes; inspect diagnostics")
                    report["cases"].append(case)
                    print(prefix, "PASS" if not findings else f"FAIL ({len(findings)})", flush=True)
            browser.close()
        pairs = {}
        for case in report["cases"]:
            pairs.setdefault(case["width"], {})[case["preference"]] = case
        report["theme_comparisons"] = []
        for width, modes in pairs.items():
            if "dark" not in modes or "light" not in modes:
                continue
            dark, light = modes["dark"], modes["light"]
            distinct = (dark["theme"]["background"] != light["theme"]["background"])
            resolved_matches = dark["theme"]["colorScheme"].startswith("dark") and light["theme"]["colorScheme"].startswith("light")
            report["theme_comparisons"].append({"width": width, "distinct_background": distinct, "resolved_color_scheme": resolved_matches})
            if args.require_themes and not (distinct and resolved_matches):
                light["findings"].append("System light/dark preference did not produce distinct resolved themes")
        if args.require_themes:
            for case in report["cases"]:
                if not case["metrics"].get("theme_toggle", {}).get("persisted"):
                    case["findings"].append("Visible theme control persistence was not verified")
    finally:
        server.shutdown()
        server.server_close()
        (out / ('report-protected.json' if args.protected_only else 'report.json')).write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    failed = sum(bool(case["findings"]) for case in report["cases"])
    print(f"{len(report['cases']) - failed}/{len(report['cases'])} cases passed; {out}")
    return 0 if args.report_only or not failed else 1


if __name__ == "__main__":
    raise SystemExit(main())
