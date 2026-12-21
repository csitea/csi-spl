// Drives chat.html's script in node against a live hub (specs/121 T105, run
// by embed_chat_pow_test.go): the visitor types one line and sends it; the
// frame mints its token, meets the hub's 428 proof of work and sends the line
// again with a proof. Passes when the box is emptied and no error is shown.
// Usage: node livehub.test.mjs <assets dir> <hub base URL> <embed id> <text>
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

const [dir, base, embed, text] = process.argv.slice(2);

class El {
  constructor(id) { this.id = id; this.children = []; this.on = {}; this.textContent = ""; this.value = ""; }
  appendChild(c) { this.children.push(c); return c; }
  addEventListener(t, f) { (this.on[t] ||= []).push(f); }
  fire(t) { for (const f of this.on[t] || []) f({ preventDefault() {} }); }
  focus() {}
  requestSubmit() { this.fire("submit"); }
}

const html = fs.readFileSync(path.join(dir, "chat.html"), "utf8");
const code = html.match(/<script>([\s\S]*?)<\/script>/)[1];
const els = {};
for (const id of ["lines", "status", "form", "text", "close", "email-form", "email", "ask-form", "ask-email"]) els[id] = new El(id);
const posts = [];
const m = new Map();
const win = {
  location: { pathname: "/embed/v1/chat", search: `?e=${embed}`, hash: "" },
  history: { replaceState() {} }, console,
  localStorage: { getItem: (k) => (m.has(k) ? m.get(k) : null), setItem: (k, v) => m.set(k, String(v)), removeItem: (k) => m.delete(k) },
  fetch: async (url, init) => {
    const r = await fetch(base + url, init);
    if (url.endsWith("/messages") && init.method === "POST") posts.push(r.status);
    return r;
  },
  URL, URLSearchParams, setInterval() {}, addEventListener() {}, crypto: globalThis.crypto, TextEncoder,
  document: { documentElement: { lang: "en" }, getElementById: (id) => els[id], createElement: (t) => new El(t) },
};
win.window = win;
win.parent = win;
vm.runInNewContext(code, win);

els.text.value = text;
els.form.fire("submit");
const done = () => els.text.value === "" || (els.status.textContent !== "" && els.status.textContent !== "Sending…");
for (let i = 0; i < 3000 && !done(); i++) await new Promise((r) => setTimeout(r, 10));
assert.equal(els.status.textContent, "", `chat says ${JSON.stringify(els.status.textContent)}; posts ${posts}`);
assert.equal(els.text.value, "", `line not sent; posts ${posts}`);
assert.deepEqual(posts, [428, 201], "want the bare post refused 428, then the solved one 201");
console.log(`ok posts=${posts}`);
