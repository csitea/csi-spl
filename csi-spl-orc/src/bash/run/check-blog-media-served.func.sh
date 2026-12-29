#!/bin/bash
#------------------------------------------------------------------------------
# @description The served blog pictures (spec 111 section 4.3, SPL-3546): a
# @description step of the WUI deploy (workflow 30), after firebase deploy and
# @description its probe. Reads the served blog index
# @description (<site>/blog-md/index.json) and, for every post that names an
# @description `image`, asks for
# @description   1. its picture, <site>/blog/img/<image>
# @description   2. the og:image its page <site>/blog/<id> names (the picture a
# @description      link preview such as LinkedIn shows)
# @description and, for every post that names a `deck` (SPL-9279), for
# @description <site>/blog/files/<deck>, which must answer 200 application/pdf.
# @description Each picture must answer 200 with an image/* content type. Fails (rc 1)
# @description naming each post, URL, status and type otherwise, or when a page
# @description names no og:image. Why: the site then answered any unknown path
# @description with its HTML (200 text/html; a missing picture is a 404 since
# @description SPL-5012), so a picture that never reached
# @description blog/img still answered 200 and a link preview showed no
# @description picture (2026-10-25-the-ai-software-making-machine, dev + prd,
# @description owner HUM-10 topic 1a494e58). An index that answers 404 or 410
# @description (a site with no blog), or no post with a picture: an INFO and
# @description rc 0. Any other answer of the index (a curl failure such as a
# @description timeout, a 5xx, any status but 200, a 200 that is not the
# @description index: an empty body, no .locales object) is wrong (SPL-6620,
# @description SPL-7737). Reads only; changes nothing.
# @description A wrong answer is retried (SPL-7737): BLOG_SERVED_RETRIES rounds,
# @description round r after BLOG_SERVED_RETRY_WAIT x r seconds. A retry asks
# @description with a cache-busting query (?spl_cb=<round>-<epoch>) and, when
# @description that is right, again without it: the URL is right only when both
# @description are, so a wrong answer the CDN keeps for readers stays wrong. Each
# @description answer is logged. The check fails only on a URL still wrong after
# @description the last round; what counts as right never changes. Why: wf 30 run
# @description 48779144605 read the index 1.4 s after the release went live and
# @description got no index, and from a box 5 of 70 picture asks timed out on a
# @description stable site, each right when asked again.
# @description Each logged answer carries its UTC time, host, CDN node, x-cache
# @description and last-modified (SPL-4968).
# @param BLOG_SITE_URL (required) - the served site, e.g. https://<site>.web.app (no default)
# @param BLOG_SERVED_MAX_TIME (optional) - seconds per request, default 20
# @param BLOG_SERVED_RETRIES (optional) - retry rounds for a wrong answer, default 5
# @param BLOG_SERVED_RETRY_WAIT (optional) - seconds x round before each retry round, default 5 (5+10+15+20+25 s)
# @param BLOG_SERVED_REASK_URLS (optional) - wrong URLs retried, the first ones; the rest stay wrong, default 12
# @example BLOG_SITE_URL=https://<site>.web.app ./run -a do_check_blog_media_served
#------------------------------------------------------------------------------
do_check_blog_media_served() {
  : "${BLOG_SITE_URL:?BLOG_SITE_URL must be set (no default), e.g. https://<site>.web.app}"
  do_require_bin curl jq || return 1
  local site="${BLOG_SITE_URL%/}" rows id img og u why n=0 e
  local -a ask=()
  rows="$(spl_blog_served_index_tries "$site/blog-md/index.json")"
  case $? in
    0) ;;
    2) do_log "INFO no blog index at $site/blog-md/index.json, it answers $rows: no pictures to check"; return 0 ;;
    *) do_log "FATAL the blog index $site/blog-md/index.json was not read, it answers $rows"; return 1 ;;
  esac
  [[ -n "$rows" ]] || { do_log "INFO no post names a picture: nothing to check"; return 0; }
  while IFS=$'\t' read -r id img; do
    if [[ "$img" == *.pdf ]]; then
      n=$((n + 1)) u="$site/blog/files/$img"
      why="$(spl_blog_served_deck "$u")" || ask+=("deck"$'\t'"$id"$'\t'"$u"$'\t'"$why")
      continue
    fi
    og="$(spl_blog_served_og "$site/blog/$id")" || { ask+=("og"$'\t'"$id"$'\t'"$site/blog/$id"$'\t'"$og"); og=""; }
    # The last separator: a URL holding ", page " stays whole and is asked as named.
    # A header holding it gives a false red, never a false green.
    og="${og%, page *}"
    for u in "$site/blog/img/$img" ${og:+"$og"}; do
      n=$((n + 1))
      why="$(spl_blog_served_image "$u")" || ask+=("image"$'\t'"$id"$'\t'"$u"$'\t'"$why")
    done
  done <<<"$rows"
  if ((${#ask[@]})); then
    for e in "${ask[@]}"; do do_log "INFO first answer wrong, to retry: $(spl_blog_served_why "$e")"; done
    spl_blog_served_retry "${ask[@]}"
    if ((${#SPL_BLOG_LEFT[@]})); then
      for e in "${SPL_BLOG_LEFT[@]}"; do do_log "FATAL blog picture not served: $(spl_blog_served_why "$e")"; done
      do_log "FATAL ${#SPL_BLOG_LEFT[@]} of the blog's pictures are not served as images on $site"
      return 1
    fi
  fi
  do_log "OK $n blog picture URL(s) on $site answer 200 image/* (each post's picture and its page's og:image; a deck: 200 application/pdf)${ask[0]:+; ${#ask[@]} right only on a retry}"
}

# spl_blog_served_why <kind TAB id TAB url TAB answer>: the failure line.
spl_blog_served_why() {
  local k id u got
  IFS=$'\t' read -r k id u got <<<"$1"
  if [[ "$k" == og ]]; then echo "$id: $u names no og:image, answers $got"
  elif [[ "$k" == deck ]]; then echo "$id: $u answers $got, not a PDF"
  else echo "$id: $u answers $got, not an image"; fi
}

# spl_blog_served_bust <url> [<round>-<epoch>]: the URL, with that cache-busting
# query when given (the CDN keys on the query; the site serves the same object).
spl_blog_served_bust() {
  [[ -n "${2:-}" ]] || { echo "$1"; return 0; }
  local sep='?'
  [[ "$1" == *\?* ]] && sep='&'
  echo "$1${sep}spl_cb=$2"
}

# spl_blog_served_again <index|og|image|deck> <url> <round>: one retry. Asks with a
# cache-busting query, then, when that is right, the URL itself, the one readers
# and link previews get. Prints the last answer and returns its rc: 0 only when
# both are right. Logs the spl_cb value asked, to find it in the CDN's log.
spl_blog_served_again() {
  local got rc cb
  cb="$3-$(date +%s)"
  got="$("spl_blog_served_$1" "$2" "$cb")"; rc=$?
  if ((rc == 0)); then
    do_log "INFO retry $3: $2 is right with spl_cb=$cb, asked again without it" >&2
    got="$("spl_blog_served_$1" "$2")"; rc=$?
  else do_log "INFO retry $3: $2 is wrong with spl_cb=$cb" >&2; fi
  echo "$got"
  return "$rc"
}

# spl_blog_served_wait <round>: sleeps BLOG_SERVED_RETRY_WAIT x round seconds;
# prints the seconds.
spl_blog_served_wait() {
  local s=$((${BLOG_SERVED_RETRY_WAIT:-5} * $1))
  sleep "$s"
  echo "$s"
}

# spl_blog_served_index_tries <url>: the index, retried while wrong. rc 0 and
# its "<id> TAB <image>" rows; rc 2 and the answer when the first ask is a 404
# or 410 (no blog, never retried); else rc 1 and the last answer. A 404 or 410
# seen only on a retry is a wrong answer: the site did not say "no blog" at first.
spl_blog_served_index_tries() {
  local got rc r s tries="${BLOG_SERVED_RETRIES:-5}"
  got="$(spl_blog_served_index "$1")"; rc=$?
  for ((r = 1; r <= tries && rc == 1; r++)); do
    s="$(spl_blog_served_wait "$r")"
    do_log "INFO retry $r of $tries (after $s s) of the index $1, it answered $got" >&2
    got="$(spl_blog_served_again index "$1" "$r")"; rc=$?
    ((rc == 2)) && rc=1
  done
  ((rc == 0 && r > 1)) && do_log "INFO the index $1 is right on retry $((r - 1))" >&2
  echo "$got"
  return "$rc"
}

# spl_blog_served_index <url> [cb]: asks once. rc 0 and the rows of a 200
# answer curl read whole that is the blog index; rc 2 and the answer on a 404
# or 410, the site has no blog; else rc 1 and the answer. A timeout or a 5xx is
# not "no blog" (SPL-6620).
spl_blog_served_index() {
  local body ans crc rows rc=1
  # The blog index: a JSON object whose .locales is an object; its rows are
  # "<id> TAB <image>" of every post naming a picture, "<id> TAB <deck>" of
  # every one naming a deck.
  local q='input | if (.locales | type) == "object" then [.locales[]?[]? | . as $e | (.image, .deck) | select(. != null) | [$e.id, .]] | unique[] | @tsv else error("not the blog index") end'
  body="$(mktemp)"
  ans="$(spl_blog_served_answer "$(spl_blog_served_bust "$1" "${2:-}")" "$body")"
  crc="${ans%%$'\n'*}" ans="${ans#*$'\n'}"
  if ((crc == 0)) && [[ "$ans" =~ ^200\  ]]; then
    # -n + input: an empty body is no index (plain jq reads it as rc 0, no rows).
    if rows="$(jq -rn "$q" "$body" 2>/dev/null)"; then
      echo "$rows"; rc=0
    else echo "$ans, not the blog index"; fi
  else
    ((crc == 0)) && [[ "$ans" =~ ^(404|410)\  ]] && rc=2
    echo "$ans"
  fi
  rm -f "$body"
  return "$rc"
}

# spl_blog_served_answer <url> [body file]: asks once; prints curl's rc, then
# "<status> <type> (at <utc>, host <host>[, node <x-served-by>][, x-cache <v>]
# [, last-modified <v>][, curl rc <n>])". The rc has its own line: a header
# holding ", curl rc " cannot read as a curl failure. -q: no .curlrc applies.
spl_blog_served_answer() {
  local raw at host h v extra="" crc=0
  raw="$(curl -q -sS -o "${2:-/dev/null}" -D - --max-time "${BLOG_SERVED_MAX_TIME:-20}" -w '%{http_code} %{content_type}' "$1" 2>/dev/null)" || crc=$?
  at="$(date -u +%FT%TZ)"
  host="${1#*://}"; host="${host%%/*}"
  for h in x-served-by x-cache last-modified; do
    v="$(awk -v h="$h:" 'tolower($1) == h { sub(/^[^:]*:[ \t]*/, ""); sub(/\r$/, ""); print; exit }' <<<"$raw")"
    [[ -n "$v" ]] && extra+=", ${h/x-served-by/node} $v"
  done
  ((crc == 0)) || extra+=", curl rc $crc"
  printf '%s\n%s\n' "$crc" "$(tail -n 1 <<<"$raw") (at $at, host $host$extra)"
}

# spl_blog_served_og <page url> [cb]: rc 0 and "<og:image URL>, page
# <answer>"; else rc 1 and the page's answer. A page curl failed on is no page,
# even with the og:image in the part that arrived.
spl_blog_served_og() {
  local body got crc meta
  body="$(mktemp)"
  got="$(spl_blog_served_answer "$(spl_blog_served_bust "$1" "${2:-}")" "$body")"
  crc="${got%%$'\n'*}" got="${got#*$'\n'}"
  meta="$(grep -m 1 -oE '<meta[^>]*property="og:image"[^>]*>' "$body" || true)"
  rm -f "$body"
  if [[ "$crc" == 0 && "$got" =~ ^200\  && "$meta" =~ content=\"([^\"]+)\" ]]; then echo "${BASH_REMATCH[1]}, page $got"; return 0; fi
  echo "$got"
  return 1
}

# spl_blog_served_image <url> [cb]: prints its answer; rc 0 when that is
# 200 image/*.
spl_blog_served_image() {
  local got
  got="$(spl_blog_served_answer "$(spl_blog_served_bust "$1" "${2:-}")")"
  got="${got#*$'\n'}"
  echo "$got"
  [[ "$got" =~ ^200\ image/ ]] && return 0
  return 1
}

# spl_blog_served_deck <url> [cb]: prints its answer; rc 0 when that is
# 200 application/pdf (the SPA page answers a missing one with 200 text/html).
spl_blog_served_deck() {
  local got
  got="$(spl_blog_served_answer "$(spl_blog_served_bust "$1" "${2:-}")")"
  got="${got#*$'\n'}"
  echo "$got"
  [[ "$got" =~ ^200\ application/pdf ]]
}

# spl_blog_served_retry <kind TAB id TAB url TAB answer>...: retries each wrong
# URL, BLOG_SERVED_RETRIES rounds with a growing wait, logging every answer; a
# page that turns right has its og:image asked in the same round. Sets
# SPL_BLOG_LEFT to the entries still wrong after the last round, and to the
# ones past BLOG_SERVED_REASK_URLS, never retried. Longest: the waits (75 s by
# default) + (rounds + 1) x the URLs x 2 asks x MAX_TIME, about 49 min; wf 30
# ends the step after 5 min (SPL-7765).
spl_blog_served_retry() {
  local tries="${BLOG_SERVED_RETRIES:-5}" max="${BLOG_SERVED_REASK_URLS:-12}" r s e k id u got og
  local -a left=("$@") next=()
  SPL_BLOG_LEFT=()
  if (($# > max)); then
    do_log "INFO retrying the first $max of the $# wrong URLs; the other $(($# - max)) stay wrong"
    SPL_BLOG_LEFT=("${left[@]:max}") left=("${left[@]:0:max}")
  fi
  for ((r = 1; r <= tries && ${#left[@]}; r++)); do
    s="$(spl_blog_served_wait "$r")" next=()
    for e in "${left[@]}"; do
      IFS=$'\t' read -r k id u _ <<<"$e"
      if ! got="$(spl_blog_served_again "$k" "$u" "$r")"; then
        do_log "INFO retry $r of $tries (after $s s): $u still wrong: $got"
        next+=("$k"$'\t'"$id"$'\t'"$u"$'\t'"$got"); continue
      fi
      do_log "INFO retry $r of $tries (after $s s): $u right: $got"
      [[ "$k" == og ]] || continue
      og="${got%, page *}"
      if got="$(spl_blog_served_again image "$og" "$r")"; then do_log "INFO retry $r of $tries: its og:image $og right: $got"
      else do_log "INFO retry $r of $tries: its og:image $og wrong: $got"; next+=("image"$'\t'"$id"$'\t'"$og"$'\t'"$got"); fi
    done
    left=("${next[@]}")
  done
  SPL_BLOG_LEFT+=("${left[@]}")
}
