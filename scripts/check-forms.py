#!/usr/bin/env python3
"""Log in to the local web app as admin (or CHECK_USER), open every page up to DEPTH clicks from the main page,
find every form, and submit each one once with the values already on the page (like pressing Save
without changing anything). Reports forms that give an error page, a server error, or an error
message. Local test copy only: forms that delete, restore, send or charge are skipped.

Usage: scripts/check-forms.py [depth] [only-path-substring]
LIST_PAGES=1 only prints the pages it found (no form is sent).
Output: one line per form, and a summary. Needs MOR_TEST_ADMIN_PASSWORD in .env.
"""
import os, re, sys, json, time
from html.parser import HTMLParser
from urllib.parse import urljoin, urlparse
import warnings
warnings.filterwarnings("ignore")
import requests
from html import unescape as html_unescape

BASE = os.environ.get("BASE", "http://localhost:3000")
# Username to log in as (default admin). For a customer, first give that user the test password
# in the LOCAL database: scripts/set-test-admin.sh does it for admin only.
USER = os.environ.get("CHECK_USER", "admin")
DEPTH = int(sys.argv[1]) if len(sys.argv) > 1 else 3
ONLY = sys.argv[2] if len(sys.argv) > 2 else ""

def env_password():
    here = os.path.dirname(os.path.abspath(__file__))
    for line in open(os.path.join(here, "..", ".env")):
        if line.startswith("MOR_TEST_ADMIN_PASSWORD="):
            return line.split("=", 1)[1].strip().strip('"').strip("'")
    sys.exit("MOR_TEST_ADMIN_PASSWORD missing in .env")

# Links and form actions never followed or submitted: they delete, undo, send, charge, log out,
# or start long jobs. The database is a local test copy, but these change it in ways that are
# hard to put back or are tested separately.
UNSAFE = re.compile(r"(destroy|destory|destroi|del_|_del\b|erase|drop|purge|wipe|discard|cancel|void|deactivat|delete|remov|logout|log_out|restore|backup_(create|new|destroy)|"
                    r"archive|generate|recalc|rerat|send|email_test|terminat|close|"
                    r"hide|unhide|split|clone|copy|import|upload|bulk|reset|truncate|clean|"
                    r"make_payment|pay|charge|refund|block|unblock|suspend|disable|enable|"
                    r"change_status|activate|install|update_all|sync|dial|call_back|test_call|"
                    r"export|download|_csv|_pdf|_xlsx|\.csv|\.pdf|\.xls|/csv|/pdf|"
                    r"login_as|change_user|try_to_login|signup|forgot|"
                    r"kill|restart|reload|stop|start)", re.I)
# Links not followed while looking for pages (GET links that change data in this old app).
LINK_UNSAFE = re.compile(r"(destroy|destory|destroi|del_|_del\b|erase|drop|purge|wipe|discard|cancel|void|deactivat|delete|remov|logout|log_out|restore|archive|generate|recalc|rerat|"
                         r"send|terminat|close|hide|split|clone|copy|reset|truncate|clean|charge|refund|"
                         r"block|suspend|disable|enable|change_status|activate|install|sync|dial|"
                         r"login_as|change_user|kill|restart|reload|stop|start|assign|make_|create|update|"
                         r"_csv|_pdf|_xlsx|export|download|confirm|accept|toggle|switch|set_|move|change|apply|position|"
                         r"add_member|add_to|_add\b|priority|swap|up\b|down\b|sent_|mark)", re.I)
# GET pages that are only downloads or are very slow and unrelated to forms.
SKIP_PAGES = re.compile(r"(\.(csv|pdf|xls|xlsx|zip|wav|mp3|png|jpg|gif|css|js)(\?|$)|/images/|/assets/|"
                        r"javascript:|mailto:|^#)", re.I)


class PageParser(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.links, self.forms = [], []
        self.confirm_links = set()  # links that ask "are you sure?" or use another method: never followed
        self.form = None
        self.select = None
        self.textarea = None
        self.title = ""
        self._in_title = False
        self.text = []

    def handle_starttag(self, tag, a):
        a = dict(a)
        if tag == "a" and a.get("href"):
            if a.get("data-method") or a.get("data-confirm") or a.get("onclick", "").find("confirm") >= 0:
                self.confirm_links.add(a["href"].split("#")[0])
                return
            self.links.append(a["href"])
        elif tag == "title":
            self._in_title = True
        elif tag == "form":
            self.form = {"action": a.get("action") or "", "method": (a.get("method") or "get").lower(),
                         "enctype": a.get("enctype", ""), "fields": [], "submits": [],
                         "onsubmit": a.get("onsubmit", ""), "id": a.get("id", "")}
            self.forms.append(self.form)
        elif self.form is None:
            return
        elif tag == "input":
            t = (a.get("type") or "text").lower()
            n = a.get("name")
            if t in ("submit", "image"):
                self.form["submits"].append((n, a.get("value", "")))
            elif not n or t in ("button", "reset"):
                return
            elif t == "file":
                self.form["has_file"] = True
            elif t in ("checkbox", "radio"):
                if t == "radio" and "checked" in a:
                    self.form.setdefault("radio_names", set()).add(n)
                if "checked" in a:
                    self.form["fields"].append((n, a.get("value", "on"), "disabled" in a))
            elif n in self.form.get("radio_names", ()):
                return  # e.g. "Global" radio chosen: the page disables the custom value boxes
            else:
                self.form["fields"].append((n, a.get("value", ""), "disabled" in a))
        elif tag == "button":
            if (a.get("type") or "submit").lower() == "submit":
                self.form["submits"].append((a.get("name"), a.get("value", "")))
        elif tag == "select" and a.get("name"):
            self.select = {"name": a["name"], "first": None, "sel": [], "multi": "multiple" in a,
                           "disabled": "disabled" in a}
        elif tag == "option" and self.select is not None:
            v = a.get("value")
            self.select["_cur"] = v
            self.select["_txt"] = ""
            self.select["_is_sel"] = "selected" in a
        elif tag == "textarea" and a.get("name"):
            self.textarea = [a["name"], "", "disabled" in a]
            self.set_cdata_mode("textarea")  # browsers read textarea content as plain text

    def handle_endtag(self, tag):
        if tag == "title":
            self._in_title = False
        elif tag == "option" and self.select is not None and "_cur" in self.select:
            v = self.select.pop("_cur")
            txt = self.select.pop("_txt", "")
            if v is None:
                v = txt.strip()
            if self.select["first"] is None:
                self.select["first"] = v
            if self.select.pop("_is_sel", False):
                self.select["sel"].append(v)
        elif tag == "select" and self.select is not None:
            s = self.select
            vals = s["sel"] or ([] if s["multi"] or s["first"] is None else [s["first"]])
            if self.form is not None and s["name"] not in self.form.get("radio_names", ()):
                for v in vals:
                    self.form["fields"].append((s["name"], v, s["disabled"]))
            self.select = None
        elif tag == "textarea" and self.textarea is not None:
            if self.form is not None:
                n, v, dis = self.textarea
                v = html_unescape(v)
                if v.startswith("\r\n"):
                    v = v[2:]
                elif v.startswith("\n"):
                    v = v[1:]  # browsers drop the newline right after <textarea>
                self.form["fields"].append((n, v, dis))
            self.textarea = None
        elif tag == "form":
            self.form = None

    def handle_data(self, d):
        if self._in_title:
            self.title += d
        if self.select is not None and "_cur" in self.select:
            self.select["_txt"] = self.select.get("_txt", "") + d
        if self.textarea is not None:
            self.textarea[1] += d
        self.text.append(d)


def parse(html):
    p = PageParser()
    try:
        p.feed(html)
    except Exception:
        pass
    # The left menu is a JavaScript tree: its page addresses are quoted strings, not <a> links.
    # Never take a quoted address that is the href of a confirm/delete link found above.
    quoted = re.findall(r"[\x27\"](/[a-z_]+/[a-z_]+(?:/[\w.-]*)*(?:\?[^\x27\"\s<>]*)?)[\x27\"]", html)
    p.links += [q for q in quoted if q not in p.confirm_links and html_unescape(q) not in p.confirm_links]
    return p


def norm(path):
    """Group pages that differ only by record id: /users/edit/12 and /users/edit/13 count once."""
    u = urlparse(path)
    p = re.sub(r"/\d+(?=/|$)", "/N", u.path)
    return p


ERROR_PATTERNS = [
    (re.compile(r"We're sorry, but something went wrong"), "500 page"),
    (re.compile(r"Action Controller: Exception caught|<h1>\s*[A-Z]\w+(::\w+)*Error"), "Rails error page"),
    (re.compile(r"undefined method|undefined local variable|NoMethodError|ActiveRecord::\w+|"
                r"Mysql2::Error|uninitialized constant|wrong number of arguments|"
                r"ActionView::Template::Error|can't be blank translation missing", re.I), "error text"),
]
# MOR shows problems in red as flash "notice" (and "warning"); "status" is the green success note.
FLASH_ERR = re.compile(r'<span id="(?:notice|warning-message)">(.*?)</span>\s*</div>', re.S | re.I)


def strip_tags(s):
    return re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", s)).strip()


def check_response(r):
    if r.status_code >= 500:
        return f"HTTP {r.status_code}"
    if r.status_code == 404:
        return "HTTP 404"
    body = r.text if "text/html" in r.headers.get("content-type", "") else ""
    for pat, what in ERROR_PATTERNS:
        m = pat.search(body)
        if m:
            return f"{what}: {m.group(0)[:100]}"
    return ""


def flash_message(body):
    out = []
    for m in FLASH_ERR.finditer(body):
        t = strip_tags(m.group(0))
        if t:
            out.append(t[:160])
    return " | ".join(out)


def main():
    s = requests.Session()
    r = s.get(BASE + "/callc/login")
    tok = re.search(r'name="authenticity_token" value="([^"]*)"', r.text).group(1)
    r = s.post(BASE + "/callc/try_to_login", data={"authenticity_token": tok, "login[username]": USER,
                                                   "login[psw]": env_password()}, allow_redirects=True)
    if "logout" not in r.text and "log_out" not in r.text:
        sys.exit("login failed")

    seen_pages, queue = set(), [("/callc/main", 0)]
    pages = {}  # url -> (parser, response)
    page_errors = []
    while queue:
        url, d = queue.pop(0)
        key = urlparse(url).path + ("?" + urlparse(url).query if urlparse(url).query else "")
        n = norm(url)
        if key in seen_pages or n in {norm(x) for x in pages}:
            continue
        seen_pages.add(key)
        try:
            r = s.get(BASE + url, timeout=60)
        except requests.RequestException as e:
            page_errors.append((url, f"timeout/error {e.__class__.__name__}"))
            continue
        if "/callc/login" in r.url:
            sys.exit(f"logged out while opening {url}")
        err = check_response(r)
        if err:
            page_errors.append((url, err))
        if "text/html" not in r.headers.get("content-type", ""):
            continue
        p = parse(r.text)
        pages[url] = p
        if d >= DEPTH:
            continue
        for h in p.links:
            full = urljoin(BASE + url, h)
            u = urlparse(full)
            if u.netloc != urlparse(BASE).netloc or SKIP_PAGES.search(h) or LINK_UNSAFE.search(u.path + '?' + u.query):
                continue
            nxt = u.path + ("?" + u.query if u.query else "")
            if nxt not in seen_pages:
                queue.append((nxt, d + 1))

    if os.environ.get("LIST_PAGES"):
        # only print the pages found (used by scripts/check-browser.mjs), submit nothing
        print("\n".join(pages))
        return
    print(f"pages opened: {len(pages)}, page errors: {len(page_errors)}", flush=True)
    for u, e in page_errors:
        print(f"PAGE-ERROR {u}: {e}", flush=True)

    # Collect forms, one per (method, normalised action, field names).
    forms, seen_forms = [], set()
    for url, p in pages.items():
        for f in p.forms:
            action = urljoin(BASE + url, f["action"] or url)
            ap = urlparse(action)
            if ap.netloc != urlparse(BASE).netloc:
                continue
            names = tuple(sorted({x[0] for x in f["fields"]}))
            key = (f["method"], norm(ap.path), names)
            if key in seen_forms:
                continue
            seen_forms.add(key)
            forms.append((url, f, action))

    results = {"ok": 0, "error": 0, "skipped": 0, "message": 0}
    for url, f, action in forms:
        ap = urlparse(action)
        label = f"{f['method'].upper()} {ap.path}{'?' + ap.query if ap.query else ''} (on {url})"
        if ONLY and ONLY not in label:
            continue
        reason = ""
        if UNSAFE.search(ap.path):
            reason = "unsafe action"
        elif f.get("has_file"):
            reason = "file upload"
        elif ap.path.startswith("/callc/login"):
            reason = "login"
        if reason:
            results["skipped"] += 1
            print(f"SKIP  {label}: {reason}", flush=True)
            continue
        data = [(n, v) for n, v, dis in f["fields"] if not dis]
        sub = next((x for x in f["submits"] if x[0]), None)
        if sub:
            data.append(sub)
        t0 = time.time()
        try:
            if f["method"] == "get":
                r = s.get(action, params=data, timeout=120)
            else:
                r = s.post(action, data=data, timeout=120, allow_redirects=True)
        except requests.RequestException as e:
            results["error"] += 1
            print(f"ERROR {label}: {e.__class__.__name__}", flush=True)
            continue
        dt = time.time() - t0
        if "/callc/login" in r.url and "login" not in ap.path:
            print(f"ERROR {label}: logged out (session lost)", flush=True)
            results["error"] += 1
            # log in again
            r2 = s.get(BASE + "/callc/login")
            tok = re.search(r'name="authenticity_token" value="([^"]*)"', r2.text).group(1)
            s.post(BASE + "/callc/try_to_login", data={"authenticity_token": tok, "login[username]": USER,
                                                       "login[psw]": env_password()})
            continue
        err = check_response(r)
        if err:
            results["error"] += 1
            print(f"ERROR {label}: {err} -> {urlparse(r.url).path} {dt:.2f}s", flush=True)
            continue
        msg = flash_message(r.text) if "text/html" in r.headers.get("content-type", "") else ""
        if msg:
            results["message"] += 1
            print(f"MSG   {label}: {msg} -> {urlparse(r.url).path} {dt:.2f}s", flush=True)
        else:
            results["ok"] += 1
            print(f"OK    {label} -> {urlparse(r.url).path} {dt:.2f}s", flush=True)
    print("forms:", len(forms), json.dumps(results), flush=True)


if __name__ == "__main__":
    main()
