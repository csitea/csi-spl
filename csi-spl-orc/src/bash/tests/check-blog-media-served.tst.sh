#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_check_blog_media_served (spec 111 4.3, SPL-3546), hermetic: a
#          stubbed curl serves a map of URL -> status, type, body.
#   1. every post's picture and its page's og:image answer 200 image/*: rc 0
#   2. a picture or og:image the site answers with its HTML (200 text/html,
#      the 2026-10-25 bug), a 404, or a page with no og:image: rc 1, each
#      post and URL named, each retried 5 times
#   3. no index / no post with a picture: rc 0; BLOG_SITE_URL unset: refused
#   4. CONTROL: a copy of the action whose type check accepts any 200 lets
#      the HTML picture through (red)
#   5. wf 30 runs it after the deploy probe, on the deployed site, under a step
#      limit (SPL-7765): the full hub wait, this limit and the rest of the job
#      fit the job's limit, and every retry wait fits the step's. CONTROL: a
#      copy with no step limit, a longer or a too short one (red)
#   6. SPL-7737: a wrong answer is retried, 5 rounds, 5/10/15/20/25 s, each
#      retry with a cache-busting query, each answer logged with its time,
#      host and CDN node (SPL-4968). Wrong once then right: rc 0, the retry
#      named in the OK line; always wrong: rc 1. CONTROL: a copy without the
#      retry reds the wrong-once site, a copy that drops the still-wrong URLs
#      greens the always-wrong site (red)
#   7. a page cut off after its og:image (curl fails on a 200) stays wrong,
#      curl's rc logged. CONTROL: a copy that ignores the rc goes green (red).
#      Only the first BLOG_SERVED_REASK_URLS wrong URLs are retried
#   8. an og:image URL holding ", page " is asked whole; a header holding it is
#      a false red, never a green; a page answering anything but 200 stays
#      wrong; no ask carries curl --retry. CONTROL for each (red)
#   9. a page always wrong is asked exactly 6 times, so an extra ask goes red
#      whatever fires it. CONTROL (red)
#  10. SPL-6620 + SPL-7737: the index read. 404 / 410 (no blog) stays green,
#      asked once; a timeout, a connection error, a cut-off body, a 5xx, any
#      other status or a 200 that is not the index (HTML, an empty body, no
#      .locales object) is red after 5 retries; the
#      SPA catch-all once then the index (wf 30 run 48779144605) is green.
#      CONTROL: the old `return 0` on any failed read, and a copy without the
#      index retry (red)
#  11. every curl call starts with -q (no .curlrc); a page header holding
#      ", curl rc " is no curl failure. CONTROL for each (red)
#  12. a page whose first answer fails on any trigger (5xx, curl rc 6..56) and
#      then answers right is green, asked 3 times. CONTROL: a copy without the
#      retry reds every row (red)
#  13. a local stub server and real curl: wrong once then right is green,
#      always wrong is red. CONTROL: a copy without the retry is red
#  14. a URL right only with the cache-busting query (the CDN keeps a wrong
#      answer for readers) is red: picture, page and index, stubbed and on the
#      local server. CONTROL: a copy that skips the ask without the query
#      greens all four (red). A 404 index seen only on a retry is red.
#      CONTROL: a copy that takes it as "no blog" is green (red)
#  15. SPL-10288: the cost of this file, counted in processes, never timed: one
#      run loads only the run file under test, and no function was missing
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
# Only the run file under test: loading all of them cost 1.3 s in each of about
# 120 runs of the action (SPL-10288). A function left out is recorded (15).
export IN_ORC_RUN=check-blog-media-served MISSING="$T/missing"
command_not_found_handle() { [[ "$1" != @(spl|do)_* ]] || echo "$1" >>"$MISSING"; return 127; }
export -f command_not_found_handle
ACTION="$PROJ_ROOT/src/bash/run/check-blog-media-served.func.sh"
W30="$APP_ROOT/.github/workflows/30_wui-build-deploy.yml"
SITE="https://site.example.com"
ID="2026-10-09-first-light"
MAP="$T/map"
mkdir -p "$T/stub" "$T/body"

# stub curl: the last argument is the URL, read without its cache-busting
# query (spl_cb=); its $MAP line "<url> <code> <type> [body]" answers, or from
# its 2nd ask on its "$MAP.then" line if it has one; an ask with the query is
# answered by its "$MAP.busted" line first, if it has one.
# -w prints "<code> <type>" after the -D headers ($MAP.node "<url> <node>"), and
# the body goes to -o, and curl exits with its "$MAP.crc" line "<url> <rc>"
# (only on an answer from $MAP, never from $MAP.then);
# otherwise the body ($T/body/<n>) on a 200 goes to stdout,
# exit 22 (as -f) on anything else.
cat >"$T/stub/curl" <<'SH'
#!/bin/bash
echo "curl $*" >>"$STUB_LOG"
url="${!#}" w=0 out="" prev="" then=0 busted=0
[[ "$url" == *spl_cb=* ]] && busted=1
url="${url%%[?&]spl_cb=*}"
for a in "$@"; do
  [[ "$a" == -w ]] && w=1
  [[ "$prev" == -o ]] && out="$a"
  prev="$a"
done
line="$(awk -v u="$url" '$1 == u { print; exit }' "$MAP")"
asks="$(awk -v u="$url" '{ x = $NF; sub(/[?&]spl_cb=.*/, "", x) } x == u { n++ } END { print n + 0 }' "$STUB_LOG")"
if ((asks > 1)) && [[ -f "$MAP.then" ]]; then
  then_line="$(awk -v u="$url" '$1 == u { print; exit }' "$MAP.then")"
  [[ -n "$then_line" ]] && line="$then_line" then=1
fi
if ((busted)) && [[ -f "$MAP.busted" ]]; then
  b_line="$(awk -v u="$url" '$1 == u { print; exit }' "$MAP.busted")"
  [[ -n "$b_line" ]] && line="$b_line" then=1
fi
[[ -n "$line" ]] || line="- 200 text/html;charset=utf-8"
read -r _ code type body <<<"$line"
if ((w)); then
  node="$(awk -v u="$url" '$1 == u { sub(/^[^ ]+ /, ""); print; exit }' "$MAP.node" 2>/dev/null)"
  [[ -n "$node" ]] && printf 'HTTP/2 %s\r\nX-Served-By: %s\r\nx-cache: MISS\r\n\r\n' "$code" "$node"
  [[ "$out" != /dev/null && -n "$out" && -n "${body:-}" ]] && cat "$BODY_DIR/$body" >"$out"
  printf '%s %s' "$code" "$type"
  crc=""
  ((then)) || crc="$(awk -v u="$url" '$1 == u { print $2; exit }' "$MAP.crc" 2>/dev/null)"
  exit "${crc:-0}"
fi
[[ "$code" == 200 ]] || exit 22
[[ -n "${body:-}" ]] && cat "$BODY_DIR/$body"
exit 0
SH
# stub sleep: no real wait; the test reads the waits from the call log
printf '#!/bin/sh\necho "sleep $*" >>"$STUB_LOG"\n' >"$T/stub/sleep"
chmod +x "$T/stub/sleep"
chmod +x "$T/stub/curl"

# site <og-image-url|-> <img-code> <img-type> <og-code> <og-type>: one post
# naming $ID.webp; "-" = its page has no og:image
site() {
  local og="$1"
  echo "{\"locales\":{\"en\":[{\"id\":\"$ID\",\"image\":\"$ID.webp\"}]}}" >"$T/body/index"
  if [[ "$og" == - ]]; then echo '<html><head><title>t</title></head></html>' >"$T/body/page"
  else echo "<html><head><meta property=\"og:image\" content=\"$og\"></head></html>" >"$T/body/page"; fi
  rm -f "$MAP.then" "$MAP.busted" "$MAP.node" "$MAP.crc"
  cat >"$MAP" <<EOF2
$SITE/blog-md/index.json 200 application/json index
$SITE/blog/$ID 200 text/html page
$SITE/blog/img/$ID.webp $2 $3
$SITE/blog/img/$ID-og.webp $4 $5
EOF2
  : >"$T/calls.log"
}
# cs [action-file] [site] [VAR=value]...: run the action; rc in $rc, output in $T/o
cs() {
  SNIPPET="source '${1:-$ACTION}'; do_check_blog_media_served" in_orc MAP="$MAP" BODY_DIR="$T/body" \
    BLOG_SITE_URL="${2-$SITE}" "${@:3}" </dev/null >"$T/o" 2>&1
  rc=$?
}
export -f in_orc
OG="$SITE/blog/img/$ID-og.webp"
# asks <url>: the curl calls for that URL, with or without a cache-busting query
asks() { awk -v u="$1" '$1 == "curl" { x = $NF; sub(/[?&]spl_cb=.*/, "", x); if (x == u) n++ } END { print n + 0 }' "$T/calls.log"; }
page_asks() { asks "$SITE/blog/$ID"; }
sleeps() { grep '^sleep ' "$T/calls.log" | awk '{ printf "%s%s", s, $2; s = " " }'; }
ALL_WAITS="5 10 15 20 25"
# no_retry <out>: a copy of the action without the retry rounds (index and pictures)
no_retry() { sed 's/r <= tries \&\& /r <= 0 \&\& /' "$ACTION" >"$1"; }

# --- 1. good ----------------------------------------------------------------
site "$OG" 200 image/webp 200 image/webp; cs
((rc == 0)) && grep -q "OK 2 blog picture URL" "$T/o" && pass "the picture and its og:image answer 200 image/*: rc 0" ||
  fail "good: rc=$rc $(cat "$T/o")"

# --- 2. not served ----------------------------------------------------------
site "$OG" 200 'text/html;charset=utf-8' 200 'text/html;charset=utf-8'; cs
((rc == 1)) && grep -q "FATAL blog picture not served: $ID: $SITE/blog/img/$ID.webp answers 200 text/html" "$T/o" && grep -q "FATAL blog picture not served: $ID: $OG answers 200 text/html" "$T/o" &&
  [[ "$(asks "$OG")" == 6 ]] && pass "the site's HTML as the picture and og:image (the 2026-10-25 bug): rc 1, both named, each asked 6 times" || fail "html: rc=$rc asks $(asks "$OG") $(cat "$T/o")"
site "$OG" 200 image/webp 200 'text/html;charset=utf-8'; cs
((rc == 1)) && grep -q "FATAL blog picture not served: .*$OG answers 200 text/html" "$T/o" && ! grep -q "img/$ID.webp answers" "$T/o" &&
  pass "only the og:image missing: rc 1, the og:image named" || fail "og only: rc=$rc $(cat "$T/o")"
site "$OG" 404 text/html 200 image/webp; cs
((rc == 1)) && grep -q "FATAL blog picture not served: .*img/$ID.webp answers 404" "$T/o" && pass "a 404 picture: rc 1" || fail "404: rc=$rc $(cat "$T/o")"
site - 200 image/webp 200 image/webp; cs
((rc == 1)) && grep -q "FATAL blog picture not served: .*$SITE/blog/$ID names no og:image" "$T/o" && [[ "$(page_asks)" == 6 ]] && pass "a page with no og:image: rc 1, asked 6 times" || fail "no og: rc=$rc asks $(page_asks) $(cat "$T/o")"

# --- 3. nothing to check / refused ------------------------------------------
: >"$MAP"; echo '<html>' >"$T/body/index"; echo "$SITE/blog-md/index.json 404 text/html" >"$MAP"; cs
((rc == 0)) && grep -q "INFO no blog index" "$T/o" && pass "no index: rc 0" || fail "no index: rc=$rc $(cat "$T/o")"
echo '{"locales":{"en":[{"id":"'"$ID"'"}]}}' >"$T/body/index"; echo "$SITE/blog-md/index.json 200 application/json index" >"$MAP"; cs
((rc == 0)) && grep -q "INFO no post names a picture" "$T/o" && pass "no post names a picture: rc 0" || fail "no picture: rc=$rc $(cat "$T/o")"
site "$OG" 200 image/webp 200 image/webp; cs "" ""
((rc != 0)) && grep -q "BLOG_SITE_URL must be set" "$T/o" && ! grep -q curl "$T/calls.log" &&
  pass "BLOG_SITE_URL unset: refused before any request" || fail "no site: rc=$rc $(cat "$T/o")"

# --- 4. control --------------------------------------------------------------
sed 's/\^200\\ image\//^200/' "$ACTION" >"$T/m-type.sh"
if cmp -s "$ACTION" "$T/m-type.sh"; then fail "CONTROL type: the sed changed nothing"; else
  site "$OG" 200 'text/html;charset=utf-8' 200 'text/html;charset=utf-8'; cs "$T/m-type.sh"
  ((rc == 0)) && pass "CONTROL: without the image/* check the HTML picture passes (red)" || fail "CONTROL type: still rc=$rc"
fi

# --- 5. decks (SPL-9279) ------------------------------------------------------
# dsite <code> <type>: a good post whose fi copy names a deck answering so
dsite() {
  site "$OG" 200 image/webp 200 image/webp
  echo "{\"locales\":{\"en\":[{\"id\":\"$ID\",\"image\":\"$ID.webp\"}],\"fi\":[{\"id\":\"$ID\",\"image\":\"$ID.webp\",\"deck\":\"$ID-deck-fi.pdf\"}]}}" >"$T/body/index"
  echo "$DECK_URL $1 $2" >>"$MAP"
}
DECK_URL="$SITE/blog/files/$ID-deck-fi.pdf"
dsite 200 application/pdf; cs
((rc == 0)) && grep -q "OK 3 blog picture URL" "$T/o" && [[ "$(asks "$DECK_URL")" == 1 && "$(page_asks)" == 1 ]] && pass "a deck answering 200 application/pdf: rc 0, asked once" || fail "deck: rc=$rc $(cat "$T/o")"
dsite 200 'text/html;charset=utf-8'; cs
((rc == 1)) && grep -q "FATAL blog picture not served: $ID: $DECK_URL answers 200 text/html.*not a PDF" "$T/o" && [[ "$(asks "$DECK_URL")" == 6 ]] &&
  pass "the site's HTML in place of a deck: rc 1, named, asked 6 times" || fail "deck html: rc=$rc asks $(asks "$DECK_URL") $(cat "$T/o")"
dsite 404 application/pdf; cs
((rc == 1)) && grep -q "$DECK_URL answers 404" "$T/o" && pass "a 404 deck: rc 1" || fail "deck 404: rc=$rc $(cat "$T/o")"
sed 's/\^200\\ application\/pdf/^200/' "$ACTION" >"$T/m-deck.sh"
if cmp -s "$ACTION" "$T/m-deck.sh"; then fail "CONTROL deck: the sed changed nothing"; else
  dsite 200 'text/html;charset=utf-8'; cs "$T/m-deck.sh"
  ((rc == 0)) && pass "CONTROL: without the application/pdf check the HTML passes as a deck (red)" || fail "CONTROL deck: rc=$rc $(cat "$T/o")"
fi

# --- 6. a wrong answer is retried; only a still-wrong one fails (SPL-7737) ---
site "$OG" 200 image/webp 200 image/webp; cs
[[ "$(asks "$OG")" == 1 && -z "$(sleeps)" ]] && pass "a good site: one ask per URL, no retry, no wait" ||
  fail "good asks: $(asks "$OG") sleeps '$(sleeps)'"

site "$OG" 200 image/webp 200 'text/html;charset=utf-8'
echo "$OG 200 image/webp" >"$MAP.then"; echo "$OG cache-test-1-HEL" >"$MAP.node"; cs
grep -E "INFO first answer wrong, to retry: $ID: $OG answers 200 text/html;charset=utf-8 \(at [0-9-]+T[0-9:]+Z, host site.example.com, node cache-test-1-HEL, x-cache MISS\), not an image" "$T/o" >/dev/null &&
  pass "a wrong first answer logs its UTC time, host, CDN node and x-cache" || fail "evidence: $(cat "$T/o")"
grep -qF "INFO retry 1 of 5 (after 5 s): $OG right: 200 image/webp" "$T/o" && [[ "$(asks "$OG")" == 3 && "$(sleeps)" == 5 ]] &&
  pass "wrong once: one retry after 5 s (with the query, then without), its answer logged, no further round" || fail "retry once: asks $(asks "$OG") sleeps '$(sleeps)' $(cat "$T/o")"
((rc == 0)) && grep -q "OK 2 blog picture URL.*; 1 right only on a retry" "$T/o" && ! grep -q FATAL "$T/o" &&
  pass "wrong once, then right: rc 0, the retry named in the OK line" || fail "cleared: rc=$rc $(cat "$T/o")"
first="$(grep "^curl .*$OG" "$T/calls.log" | sed -n 1p)" second="$(grep "^curl .*$OG" "$T/calls.log" | sed -n 2p)" third="$(grep "^curl .*$OG" "$T/calls.log" | sed -n 3p)"
[[ "$first" == *"$OG" && "$second" =~ $OG\?spl_cb=1-[0-9]+$ && "$third" == *"$OG" ]] && grep -qF "INFO retry 1: $OG is right with ${second##*\?}, asked again without it" "$T/o" &&
  pass "the first ask has no query, the retry asks with ?spl_cb=1-<epoch> (logged), then without" ||
  fail "cache-bust: '$first' / '$second' / '$third' $(cat "$T/o")"
grep -E "FATAL|retry" "$T/o" | sed 's/^/  | /'
no_retry "$T/m-noretry.sh"
if cmp -s "$ACTION" "$T/m-noretry.sh"; then fail "CONTROL no retry: the sed changed nothing"; else
  site "$OG" 200 image/webp 200 'text/html;charset=utf-8'; echo "$OG 200 image/webp" >"$MAP.then"; cs "$T/m-noretry.sh"
  ((rc == 1)) && pass "CONTROL: a copy without the retry reds the wrong-once site (red)" || fail "CONTROL no retry: still rc=$rc"
fi

site "$OG" 200 image/webp 200 'text/html;charset=utf-8'; cs
((rc == 1)) && grep -qF "INFO retry 5 of 5 (after 25 s): $OG still wrong: 200 text/html" "$T/o" && grep -q "FATAL blog picture not served: $ID: $OG answers 200 text/html" "$T/o" &&
  grep -q "FATAL 1 of the blog's pictures" "$T/o" && [[ "$(asks "$OG")" == 6 && "$(sleeps)" == "$ALL_WAITS" ]] &&
  pass "a picture always served as HTML: rc 1 after 5 retries, waits $ALL_WAITS s" || fail "always wrong: rc=$rc asks $(asks "$OG") sleeps '$(sleeps)' $(cat "$T/o")"
busted=0
for r in 1 2 3 4 5; do [[ "$(grep -c "^curl .*$OG?spl_cb=$r-[0-9]*$" "$T/calls.log")" == 1 ]] && busted=$((busted + 1)); done
((busted == 5)) && pass "each of the 5 retries carries its own ?spl_cb=<round>-<epoch>" || fail "cache-bust rounds: $busted of 5"
sed 's/^  SPL_BLOG_LEFT+=("${left\[@\]}")$/  :/' "$ACTION" >"$T/m-drop.sh"
if cmp -s "$ACTION" "$T/m-drop.sh"; then fail "CONTROL drop: the sed changed nothing"; else
  cs "$T/m-drop.sh"
  ((rc == 0)) && pass "CONTROL: a copy that drops the still-wrong URLs greens the always-wrong site (red)" || fail "CONTROL drop: still rc=$rc"
fi

site - 200 image/webp 200 image/webp
echo "<html><head><meta property=\"og:image\" content=\"$OG\"></head></html>" >"$T/body/page2"
echo "$SITE/blog/$ID 200 text/html page2" >"$MAP.then"; cs
((rc == 0)) && grep -qF "INFO retry 1 of 5 (after 5 s): $SITE/blog/$ID right: $OG, page 200 text/html (at " "$T/o" &&
  grep -qF "INFO retry 1 of 5: its og:image $OG right: 200 image/webp" "$T/o" && [[ "$(page_asks)" == 3 && "$(asks "$OG")" == 2 ]] &&
  pass "a page with no og:image that clears on retry 1: its og:image asked then, rc 0" || fail "page cleared: rc=$rc asks $(page_asks) $(cat "$T/o")"
site - 200 image/webp 200 'text/html;charset=utf-8'; echo "$SITE/blog/$ID 200 text/html page2" >"$MAP.then"; cs
((rc == 1)) && grep -q "FATAL blog picture not served: $ID: $OG answers 200 text/html" "$T/o" && [[ "$(page_asks)" == 3 && "$(asks "$OG")" == 5 ]] &&
  pass "a page that clears whose og:image stays HTML: rc 1, the og:image retried in the rounds left" || fail "page cleared, og wrong: rc=$rc page $(page_asks) og $(asks "$OG") $(cat "$T/o")"

# --- 7. a page cut off mid-body; the retry cap ---------------------------------
for crc in 18 28; do
  site "$OG" 200 image/webp 200 image/webp; echo "$SITE/blog/$ID $crc" >"$MAP.crc"; cs
  ((rc == 1)) && grep -q "FATAL blog picture not served: $ID: $SITE/blog/$ID names no og:image, answers 200 text/html.*curl rc $crc" "$T/o" && [[ "$(page_asks)" == 6 ]] &&
    pass "a page with its og:image, cut off with curl rc $crc every time: rc 1, the rc logged, asked 6 times" || fail "cut off $crc: rc=$rc asks $(page_asks) $(cat "$T/o")"
done
sed 's/"$crc" == 0 && //' "$ACTION" >"$T/m-crc.sh"
if cmp -s "$ACTION" "$T/m-crc.sh"; then fail "CONTROL cut off: the sed changed nothing"; else
  cs "$T/m-crc.sh"
  ((rc == 0)) && pass "CONTROL: a copy that ignores curl's rc passes the cut-off page (red)" || fail "CONTROL cut off: still rc=$rc"
fi

site "$OG" 200 'text/html;charset=utf-8' 200 'text/html;charset=utf-8'; cs "" "$SITE" BLOG_SERVED_REASK_URLS=1
((rc == 1)) && grep -q "retrying the first 1 of the 2 wrong URLs; the other 1 stay wrong" "$T/o" && [[ "$(asks "$OG")" == 1 && "$(asks "$SITE/blog/img/$ID.webp")" == 6 ]] &&
  grep -q "FATAL 2 of the blog's pictures" "$T/o" && pass "only the first BLOG_SERVED_REASK_URLS wrong URLs are retried, the rest stay wrong: the wait stays bounded" || fail "cap: rc=$rc $(cat "$T/o")"

# --- 8. the og URL, the page's status, no retry inside an ask (R7 c-318) ------
site "$OG, page 2" 200 image/webp 200 image/webp; cs
((rc == 1)) && grep -q "$ID: $OG, page 2 answers 200 text/html" "$T/o" &&
  pass "an og:image URL holding ', page ' is asked whole, only its shorter URL exists: rc 1" || fail "og sep: rc=$rc $(cat "$T/o")"
sed 's/og="${og%, page \*}"/og="${og%%, page *}"/' "$ACTION" >"$T/m-sep.sh"
if cmp -s "$ACTION" "$T/m-sep.sh"; then fail "CONTROL og sep: the sed changed nothing"; else
  cs "$T/m-sep.sh"
  ((rc == 0)) && pass "CONTROL: a copy cutting at the first separator passes that page (red)" || fail "CONTROL og sep: still rc=$rc"
fi

site "$OG" 200 image/webp 200 image/webp; echo "$SITE/blog/$ID cache, page 9" >"$MAP.node"; cs
((rc == 1)) && grep -qF "$OG, page 200 text/html (at " "$T/o" &&
  pass "the known limit: a page header holding ', page ' is a false red, never a false green" || fail "header limit: rc=$rc $(cat "$T/o")"

for code in 201 302 404 500; do
  site "$OG" 200 image/webp 200 image/webp; sed -i "s|^$SITE/blog/$ID 200 |$SITE/blog/$ID $code |" "$MAP"; cs
  ((rc == 1)) && grep -q "$SITE/blog/$ID names no og:image, answers $code text/html" "$T/o" && [[ "$(page_asks)" == 6 ]] &&
    pass "a page always answering $code with its og:image: rc 1, asked 6 times" || fail "page $code: rc=$rc asks $(page_asks) $(cat "$T/o")"
done
sed 's/"$got" =~ ^200\\  && //' "$ACTION" >"$T/m-status.sh"
if cmp -s "$ACTION" "$T/m-status.sh"; then fail "CONTROL page status: the sed changed nothing"; else
  cs "$T/m-status.sh"
  ((rc == 0)) && pass "CONTROL: a copy that accepts any page status passes the 500 page (red)" || fail "CONTROL page status: still rc=$rc"
fi

curls() { grep -c '^curl ' "$T/calls.log"; }
retries() { grep -cE '^curl .*--retry' "$T/calls.log"; }
site "$OG" 200 image/webp 200 image/webp; cs
[[ "$(curls)" == 4 && "$(retries)" == 0 ]] && pass "a good site: none of its 4 asks carries --retry" || fail "retry good: $(curls) asks, $(retries) retries"
site "$OG" 200 'text/html;charset=utf-8' 200 'text/html;charset=utf-8'; cs
[[ "$(curls)" == 14 && "$(retries)" == 0 ]] && pass "a failing site: none of its 14 asks and retries carries curl --retry" || fail "retry failing: $(curls) asks, $(retries) retries"
sed 's/curl -/curl --retry 3 --retry-all-errors -/' "$ACTION" >"$T/m-retry.sh"
if cmp -s "$ACTION" "$T/m-retry.sh"; then fail "CONTROL retry: the sed changed nothing"; else
  site "$OG" 200 image/webp 200 image/webp; cs "$T/m-retry.sh"
  [[ "$(retries)" == 4 ]] && pass "CONTROL: a copy with a retry inside its curl is seen on all 4 asks (red)" || fail "CONTROL retry: $(retries) of $(curls)"
fi

# --- 9. the page's ask count holds, whatever would fire an extra ask ----------
sed '/^  meta="\$(grep -m 1 /i\  got="$(spl_blog_served_answer "$1" "$body")"' "$ACTION" >"$T/m-pagecount.sh"
if cmp -s "$ACTION" "$T/m-pagecount.sh"; then fail "CONTROL page count: the sed changed nothing"; else
  site "$OG" 200 image/webp 200 image/webp; echo "$SITE/blog/$ID 18" >"$MAP.crc"; cs "$T/m-pagecount.sh"
  ((rc == 1)) && [[ "$(page_asks)" == 12 ]] && pass "CONTROL: a copy with a second page ask is counted, 12 asks not 6 (red)" || fail "CONTROL page count: rc=$rc asks $(page_asks)"
fi

# --- 10. the index read: no blog is green, a wrong read is retried (SPL-6620, SPL-7737)
# Measured 2026-11-26 (curl -q -sS -w '%{http_code} %{content_type}'): a site
# with no blog-md/index.json and no catch-all answers 404 text/html
# (csi-spl-dev-ws-hidden-12.web.app, csi-spl-prd-ws-hidden-12.web.app, a
# web.app site that does not exist); our site's SPA catch-all answers a missing
# .json 200 text/html (csi-spl-dev-site.web.app/blog-md/no-such-index.json),
# which is not the index and stays red.
IDX="$SITE/blog-md/index.json"
index_site() { site "$OG" 200 image/webp 200 image/webp; sed -i "s|^$IDX .*|$IDX $1|" "$MAP"; [[ -z "${2:-}" ]] || echo "$IDX $2" >"$MAP.crc"; }
# rows: <name>|<index answer: code type [body]>|<curl rc or empty>|<rc>|<log line, ERE>
NB="FATAL the blog index $IDX was not read, it answers"
INDEX_ROWS=(
  "no blog, 404|404 text/html||0|INFO no blog index at $IDX, it answers 404 text/html"
  "no blog, 410|410 text/html||0|INFO no blog index at $IDX, it answers 410 text/html"
  "timeout|000 -|28|1|$NB 000 - .*curl rc 28"
  "connection refused|000 -|7|1|$NB 000 - .*curl rc 7"
  "host not found|000 -|6|1|$NB 000 - .*curl rc 6"
  "tls failure|000 -|35|1|$NB 000 - .*curl rc 35"
  "reset mid-body|200 application/json index|56|1|$NB 200 application/json .*curl rc 56"
  "cut off|200 application/json index|18|1|$NB 200 application/json .*curl rc 18"
  "500|500 text/html||1|$NB 500 text/html"
  "502|502 text/html||1|$NB 502 text/html"
  "503|503 text/html||1|$NB 503 text/html"
  "504|504 text/html||1|$NB 504 text/html"
  "403|403 text/html||1|$NB 403 text/html"
  "429|429 text/html||1|$NB 429 text/html"
  "301|301 text/html||1|$NB 301 text/html"
  "SPA catch-all, 200 html|200 text/html page||1|$NB 200 text/html .*, not the blog index"
  "200 json, empty body|200 application/json empty||1|$NB 200 application/json .*, not the blog index"
  "200 json, no .locales|200 application/json noloc||1|$NB 200 application/json .*, not the blog index"
)
: >"$T/body/empty"; echo '{}' >"$T/body/noloc"
index_rows() { # <action>: runs every row; prints "<name>|<curl rc>|<want>|<rc>|<index asks>|<logged 0/1>"
  local row name ans crc want line
  for row in "${INDEX_ROWS[@]}"; do
    IFS='|' read -r name ans crc want line <<<"$row"
    index_site "$ans" "$crc"; cs "$1"
    echo "$name|$crc|$want|$rc|$(asks "$IDX")|$(grep -qE -- "$line" "$T/o" && echo 1 || echo 0)"
  done
}
index_rows "$ACTION" >"$T/idx.head"
while IFS='|' read -r name crc want got n logged; do
  wantn=6; ((want == 0)) && wantn=1
  ((got == want && n == wantn && logged == 1)) && pass "index ${name}${crc:+, curl rc $crc}: rc $want, asked $wantn time(s), the answer logged" ||
    fail "index ${name}${crc:+, curl rc $crc}: rc=$got want $want, asks $n want $wantn, logged $logged"
done <"$T/idx.head"
awk -F'|' 'BEGIN { printf "  | %-26s | %-7s | rc | asks\n", "index answer", "curl rc" } { printf "  | %-26s | %-7s | %-2s | %s\n", $1, $2, $4, $5 }' "$T/idx.head"

sed 's/was not read, it answers $rows"; return 1 ;;/was not read, it answers $rows"; return 0 ;;/' "$ACTION" >"$T/m-index.sh"
if cmp -s "$ACTION" "$T/m-index.sh"; then fail "CONTROL index: the sed changed nothing"; else
  index_rows "$T/m-index.sh" >"$T/idx.m"
  greens=$(awk -F'|' '$1 !~ /^no blog/ && $4 == 0' "$T/idx.m" | wc -l)
  ((greens == 16)) && pass "CONTROL: the old return 0 on any failed read greens all 16 failed-read rows (red)" ||
    fail "CONTROL index: $greens of 16 green"
fi
no_retry "$T/m-idxretry.sh"
for first in "503 text/html" "200 text/html page"; do
  index_site "$first"; echo "$IDX 200 application/json index" >"$MAP.then"; cs
  ((rc == 0)) && [[ "$(asks "$IDX")" == 3 ]] && grep -qF "INFO the index $IDX is right on retry 1" "$T/o" &&
    pass "an index answering '$first' first and the index right after: rc 0, asked 3 times" || fail "index '$first' then index: rc=$rc asks $(asks "$IDX") $(cat "$T/o")"
  index_site "$first"; echo "$IDX 200 application/json index" >"$MAP.then"; cs "$T/m-idxretry.sh"
  ((rc == 1)) && pass "CONTROL: a copy without the index retry reds that site (red)" || fail "CONTROL index retry '$first': still rc=$rc"
done

# --- 11. -q on every curl; a header holding ", curl rc " (c-292 N2, N3) -------
noq() { grep '^curl ' "$T/calls.log" | grep -vc '^curl -q '; }
site "$OG" 200 image/webp 200 image/webp; cs; good_noq=$(noq)
site "$OG" 200 'text/html;charset=utf-8' 200 'text/html;charset=utf-8'; cs
[[ "$good_noq" == 0 && "$(noq)" == 0 ]] && pass "every curl call starts with -q, on a good and a failing site" || fail "-q: $good_noq and $(noq) calls without it"
sed 's/curl -q /curl /' "$ACTION" >"$T/m-q.sh"
if cmp -s "$ACTION" "$T/m-q.sh"; then fail "CONTROL -q: the sed changed nothing"; else
  site "$OG" 200 image/webp 200 image/webp; cs "$T/m-q.sh"
  [[ "$(noq)" == 4 ]] && pass "CONTROL: a copy without -q is seen on all 4 asks (red)" || fail "CONTROL -q: $(noq) of $(grep -c '^curl ' "$T/calls.log")"
fi
site "$OG" 200 image/webp 200 image/webp; echo "$SITE/blog/$ID cache, curl rc 9" >"$MAP.node"; cs
((rc == 0)) && pass "a page header holding ', curl rc ' is no curl failure: rc 0" || fail "header rc: rc=$rc $(cat "$T/o")"
sed 's/"$crc" == 0 \&\& /"$got" != *", curl rc "* \&\& /' "$ACTION" >"$T/m-hdr.sh"
if cmp -s "$ACTION" "$T/m-hdr.sh"; then fail "CONTROL header: the sed changed nothing"; else
  cs "$T/m-hdr.sh"
  ((rc == 1)) && pass "CONTROL: a copy reading the rc from the answer text is a false red on that header (red)" || fail "CONTROL header: rc=$rc"
fi

# --- 12. a page wrong on its first answer, whatever trigger, then right -------
# rows: <first page answer: code type [body]>|<curl rc or empty>
PAGE_ROWS=("500 text/html|" "502 text/html|" "503 text/html|" "504 text/html|"
  "000 -|6" "000 -|7" "000 -|28" "000 -|35" "200 text/html page|18" "200 text/html page|56")
page_rows() { # <action>: prints "<first answer>|<crc>|<rc>|<page asks>"
  local row ans crc
  for row in "${PAGE_ROWS[@]}"; do
    IFS='|' read -r ans crc <<<"$row"
    site "$OG" 200 image/webp 200 image/webp; sed -i "s|^$SITE/blog/$ID .*|$SITE/blog/$ID $ans|" "$MAP"
    echo "$SITE/blog/$ID 200 text/html page" >"$MAP.then"; [[ -z "$crc" ]] || echo "$SITE/blog/$ID $crc" >"$MAP.crc"
    cs "$1"; echo "$ans|$crc|$rc|$(page_asks)"
  done
}
page_rows "$ACTION" >"$T/page.head"
while IFS='|' read -r ans crc got n; do
  ((got == 0 && n == 3)) && pass "a page answering '${ans%% page}'${crc:+, curl rc $crc} first and 200 after: rc 0, asked 3 times" ||
    fail "page '$ans' crc '$crc': rc=$got asks $n"
done <"$T/page.head"
page_rows "$T/m-noretry.sh" >"$T/page.m"
reds=$(awk -F'|' '$3 == 1' "$T/page.m" | wc -l)
((reds == ${#PAGE_ROWS[@]})) && pass "CONTROL: a copy without the retry reds all ${#PAGE_ROWS[@]} rows (red)" || fail "CONTROL page rows: $reds of ${#PAGE_ROWS[@]} red"

# --- 13. a real stub server, real curl (SPL-7737) -----------------------------
# A local HTTP server plays the site: "once" answers each picture with the SPA
# HTML on its first ask and the picture after (a CDN not yet holding the new
# release); "always" answers the HTML every time; "canon" answers the picture
# only to an ask with the cache-busting query (a wrong answer the CDN keeps). Its log shows each path as
# asked, with the cache-busting query.
cat >"$T/srv.py" <<'PY'
import http.server, sys, collections
mode, portfile, log = sys.argv[1], sys.argv[2], sys.argv[3]
asked = collections.Counter()
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.split("?")[0]
        asked[path] += 1
        with open(log, "a") as f:
            f.write(self.path + "\n")
        port = self.server.server_address[1]
        body, ctype = b"<html>spa</html>", "text/html"
        if path == "/blog-md/index.json":
            body, ctype = b'{"locales":{"en":[{"id":"p1","image":"p1.webp"}]}}', "application/json"
        elif path == "/blog/p1":
            body = ('<html><head><meta property="og:image" content="http://127.0.0.1:%d/blog/img/p1-og.webp"></head></html>' % port).encode()
        elif path.startswith("/blog/img/") and not (mode == "always" or asked[path] == 1 or (mode == "canon" and "spl_cb=" not in self.path)):
            body, ctype = b"RIFF0000WEBP", "image/webp"
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *a):
        pass
srv = http.server.HTTPServer(("127.0.0.1", 0), H)
with open(portfile + ".tmp", "w") as f:
    f.write(str(srv.server_address[1]))
import os
os.rename(portfile + ".tmp", portfile)
srv.serve_forever()
PY
# serve <once|always|canon> <action>: runs the action against a fresh server; rc in $rc
serve() {
  local pid port
  rm -f "$T/srv.port" "$T/srv.log"
  python3 -I "$T/srv.py" "$1" "$T/srv.port" "$T/srv.log" & pid=$!
  if ! wait_event 10 test -s "$T/srv.port"; then kill "$pid"; rc=99; return; fi
  port="$(cat "$T/srv.port")"
  mv "$T/stub/curl" "$T/curl.off"; : >"$T/calls.log"
  cs "$2" "http://127.0.0.1:$port" BLOG_SERVED_MAX_TIME=5
  mv "$T/curl.off" "$T/stub/curl"
  kill "$pid"; wait "$pid" 2>/dev/null
}
srv_asks() { grep -c "^$1\(?spl_cb=[0-9]*-[0-9]*\)\?$" "$T/srv.log"; }
if command -v python3 >/dev/null; then
  serve once "$ACTION"
  ((rc == 0)) && [[ "$(srv_asks /blog/img/p1.webp)" == 3 && "$(srv_asks /blog/img/p1-og.webp)" == 3 ]] &&
    grep -q '^/blog/img/p1.webp?spl_cb=1-[0-9]*$' "$T/srv.log" && grep -q "OK 2 blog picture URL.*; 2 right only on a retry" "$T/o" &&
    pass "stub server, wrong once then right: rc 0, each picture asked 3 times, the retry with the query and without" ||
    fail "server once: rc=$rc $(tr '\n' ' ' <"$T/srv.log") $(cat "$T/o")"
  serve always "$ACTION"
  ((rc == 1)) && [[ "$(srv_asks /blog/img/p1.webp)" == 6 && "$(srv_asks /blog/img/p1-og.webp)" == 6 ]] && grep -q "FATAL 2 of the blog's pictures" "$T/o" &&
    pass "CONTROL: stub server, always wrong: rc 1, each picture asked 6 times (red)" || fail "server always: rc=$rc $(tr '\n' ' ' <"$T/srv.log") $(cat "$T/o")"
  serve once "$T/m-noretry.sh"
  ((rc == 1)) && pass "CONTROL: stub server, wrong once, a copy without the retry: rc 1 (red)" || fail "server once, no retry: rc=$rc"
else fail "python3 is required for the stub server"; fi

# --- 14. right only with the cache-busting query: what readers get is wrong ---
sed '/^    got="$("spl_blog_served_$1" "$2")"; rc=$?$/d' "$ACTION" >"$T/m-canon.sh"
cmp -s "$ACTION" "$T/m-canon.sh" && fail "CONTROL canon: the sed changed nothing"
canon_site() { # <picture|page|index>: its URL is right only with the query; sets $u
  site "$OG" 200 image/webp 200 image/webp
  case "$1" in
    picture) u="$SITE/blog/img/$ID.webp"; echo "$u 200 image/webp" ;;
    page) u="$SITE/blog/$ID"; echo "$u 200 text/html page" ;;
    index) u="$IDX"; echo "$u 200 application/json index" ;;
  esac >"$MAP.busted"
  sed -i "s|^$u .*|$u 200 text/html spa|" "$MAP"
}
echo '<html>spa</html>' >"$T/body/spa"
for what in picture page index; do
  canon_site "$what"; cs
  ((rc == 1)) && grep -q "FATAL .*$u .*200 text/html" "$T/o" && [[ "$(asks "$u")" == 11 ]] &&
    grep -qE "INFO retry 5: $u is right with spl_cb=5-[0-9]+, asked again without it" "$T/o" &&
    pass "$what right only with the cache-busting query: rc 1 after 5 retries, both answers logged" || fail "canon $what: rc=$rc asks $(asks "$u") $(cat "$T/o")"
  canon_site "$what"; cs "$T/m-canon.sh"
  ((rc == 0)) && pass "CONTROL: a copy that skips the ask without the query greens that $what (red)" || fail "CONTROL canon $what: still rc=$rc"
done
serve canon "$ACTION"
((rc == 1)) && grep -q "FATAL 2 of the blog's pictures" "$T/o" && pass "stub server, pictures right only with the query: rc 1" || fail "server canon: rc=$rc $(cat "$T/o")"
serve canon "$T/m-canon.sh"
((rc == 0)) && pass "CONTROL: stub server, a copy that skips the ask without the query: rc 0 (red)" || fail "CONTROL server canon: still rc=$rc"

sed '/^    ((rc == 2)) && rc=1$/d' "$ACTION" >"$T/m-late404.sh"
cmp -s "$ACTION" "$T/m-late404.sh" && fail "CONTROL late 404: the sed changed nothing"
index_site "503 text/html"; echo "$IDX 404 text/html" >"$MAP.then"; cs
((rc == 1)) && grep -qE "$NB 404 text/html" "$T/o" && [[ "$(asks "$IDX")" == 6 ]] &&
  pass "an index answering 503 first and 404 on every retry: rc 1, not 'no blog'" || fail "late 404: rc=$rc asks $(asks "$IDX") $(cat "$T/o")"
: >"$T/calls.log"; cs "$T/m-late404.sh"
((rc == 0)) && pass "CONTROL: a copy that takes a late 404 as 'no blog' is green (red)" || fail "CONTROL late 404: still rc=$rc"

# --- 15. the cost: processes, never seconds (SPL-10288) -----------------------
# cost: the dirname calls one run on a good site starts, in $n (a run file calls
# dirname at load)
mkdir -p "$T/shim"
printf '#!/bin/sh\necho dirname >>"%s/starts"\nexec "%s" "$@"\n' "$T" "$(command -v dirname)" >"$T/shim/dirname"
chmod +x "$T/shim/dirname"
cost() {
  site "$OG" 200 image/webp 200 image/webp; : >"$T/starts"
  PATH="$T/shim:$PATH" cs; n=$(grep -c . "$T/starts")
}
[[ ! -s "$MISSING" ]] && pass "no run file is missing from IN_ORC_RUN" || fail "add the run file of: $(sort -u "$MISSING" | xargs)"
cost
((rc == 0 && n <= 8)) && pass "one run does not load every run file (at most 8 dirname)" || fail "one run: rc=$rc, $n dirname, over 8: are all run files loaded again?"
IN_ORC_RUN="" cost
((rc == 0 && n > 8)) && pass "CONTROL: all run files loaded start over 8 dirname (red)" || fail "CONTROL cost: rc=$rc, $n dirname"

# --- 5. wf 30 wiring ----------------------------------------------------------
if command -v yq >/dev/null; then
  steps=$(yq -r '.jobs.deploy.steps[].name' "$W30")
  at() { grep -nF -- "$1" <<<"$steps" | tail -1 | cut -d: -f1; }
  p=$(at "Probe the deployed commit"); c=$(at "Check the served blog pictures")
  if [[ -n "$p" && -n "$c" ]] && ((p < c)); then pass "wf 30: the served check runs after the deploy probe ($p < $c)"
  else fail "wf 30 order: probe=$p check=$c"; fi
  run=$(yq -r '.jobs.deploy.steps[] | select(.name == "Check the served blog pictures (do_check_blog_media_served)") | .run' "$W30")
  grep -q 'BLOG_SITE_URL="https://${SITE}.web.app" ./csi-spl-orc/run -a do_check_blog_media_served' <<<"$run" &&
    pass "wf 30: the step checks the deployed site" || fail "wf 30 run line: '$run'"
  # SPL-7765: retries that all time out take ~49 min (75 s of waits + 144 asks x
  # 20 s), so the job's 50 min limit could cancel the deploy, its record too.
  # REST: the other steps, each at its longest of 80 legs (2026-12-30), 14.3 min.
  REST=15
  dflt() { sed -n "s/.*\${$1:-\([0-9]*\)}.*/\1/p;T;q" "$ACTION"; }
  # step_fits <workflow>: rc 0 when the step's limit is set and fits; $why says
  step_fits() {
    local job step hub tries wait waits
    job=$(yq -r '.jobs.deploy."timeout-minutes"' "$1")
    step=$(yq -r '.jobs.deploy.steps[] | select(.name == "Check the served blog pictures (do_check_blog_media_served)") | ."timeout-minutes"' "$1")
    hub=$(yq -r '.jobs.deploy.steps[] | select(.id == "hubwait") | .env.TIMEOUT_S' "$1")
    tries=$(dflt BLOG_SERVED_RETRIES) wait=$(dflt BLOG_SERVED_RETRY_WAIT)
    why="job=$job step=$step hub=${hub}s rest=$REST tries=$tries wait=$wait"
    [[ "$job" =~ ^[0-9]+$ && "$step" =~ ^[0-9]+$ && "$hub" =~ ^[0-9]+$ && -n "$tries" && -n "$wait" ]] || return 1
    # both retry phases, the index and the pictures, + 60 s of asks (41 s at most measured)
    waits=$((2 * wait * tries * (tries + 1) / 2 + 60))
    ((hub + (step + REST) * 60 <= job * 60 && waits <= step * 60))
  }
  step_fits "$W30" && pass "wf 30: the blog check's step limit fits the job's, and the retry waits fit it ($why)" || fail "wf 30 step limit: $why"
  n=$(grep -nF 'name: Check the served blog pictures' "$W30" | cut -d: -f1)
  for lim in none 10 2; do
    sed "$n,\$ { /^        timeout-minutes: 5\$/ { $([[ $lim == none ]] && echo d || echo "s/5/$lim/"); }; }" "$W30" >"$T/w30-$lim.yml"
    if cmp -s "$W30" "$T/w30-$lim.yml"; then fail "CONTROL step limit $lim: the sed changed nothing"
    elif step_fits "$T/w30-$lim.yml"; then fail "CONTROL step limit $lim: still fits ($why)"
    else pass "CONTROL: a wf 30 copy with step limit $lim does not fit ($why) (red)"; fi
  done
else fail "yq is required"; fi

((fails == 0)) && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
