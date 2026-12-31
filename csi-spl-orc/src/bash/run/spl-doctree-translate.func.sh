#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description The first machine translation of a Qto document (spec 202 section
# @description 6.1, SPL-7156): makes the translation (translation-add, made_by gct),
# @description sends each section's title and body to Google Cloud Translation, writes
# @description them, runs the language check (do_spl_lang_review_gct, LANG_GCT_DOC) and
# @description publishes when the check passed and the source did not change meanwhile.
# @description Code, link targets, {placeholders}, anchors and the layout stay as they
# @description are. Prints a line per section, never its text. A translation that is
# @description already there is not touched. The API is called as the env's project SA.
# @description Exit 0 published (or a dry run), 1 a draft is left, 2 nothing was written.
# @param DOC (required) - the source document's id
# @param DOC_LANG (required) - the language's two-letter code; not LANG, which is the shell's own locale
# @param TENANT_ID (required) - the workspace, as for do_spl_desk_doctree
# @param DESK_AGENT (required) - the seat the document is read and written as
# @param ENV (optional) - default dev
# @param DRY_RUN (optional) - 1 (default) prints the sections and their sizes, sends and writes nothing; 0 needs AGENT_ID = DESK_AGENT
# @param LANG_GCT_ENDPOINT (optional) - as for do_spl_lang_review_gct
# @example ENV=dev TENANT_ID=t1 DESK_AGENT=<id> DOC=<source id> DOC_LANG=fi ./run -a do_spl_doctree_translate
#------------------------------------------------------------------------------

# spl_dtt_call <verb and arguments> [file]: one do_spl_desk_doctree call, its
# answer in $tmp/out. A failed one returns 1 and leaves a reason in $why, never
# empty: only the last line of its output (the lines before it may hold text of
# the document), or its exit code when it said nothing there.
spl_dtt_call() {
  local rc f
  (ENV="$env" DOCTREE_ARGS="$1" DOCTREE_IN="${2:-}" SPOOL_DOCTREE_LOCALE="" do_spl_desk_doctree) >"$tmp/out" 2>"$tmp/err" && return 0
  rc=$?
  for f in out err; do
    why="$(tail -n 1 "$tmp/$f")"
    [[ "$why" != *[![:space:]]* ]] || return 1
  done
  why="the call failed with exit code $rc and gave no reason"
  return 1
}

# spl_dtt_source: read DOC; 1 with a FATAL when it cannot get a first translation.
spl_dtt_source() {
  local root no
  spl_dtt_call "head $DOC" || { do_log "FATAL doctree-translate: cannot read document $DOC: $why"; return 1; }
  root="$(jq -er .root "$tmp/out" 2>/dev/null)" && no="$(jq -r --arg l "$DOC_LANG" '
    if .source_doc_id != .doc_id then "is a translation, of document \(.source_doc_id)"
    elif .lang == $l then "is written in \($l) itself"
    else (.translations[]? | select(.lang == $l) | "has a translation in \($l): document \(.doc_id), \(.state), made by \(.made_by)") // "" end' "$tmp/out")" ||
    { do_log "FATAL doctree-translate: the head of document $DOC is not readable"; return 1; }
  [[ -z "$no" ]] || { do_log "FATAL doctree-translate: document $DOC $no; nothing was changed"; return 1; }
  spl_dtt_call "read $DOC --item $root" || { do_log "FATAL doctree-translate: cannot read document $DOC: $why"; return 1; }
}

# spl_dtt_write <translation id> <failed>: write the texts of $tmp/plan, a line
# per section; after the first failed call, or with <failed> 1, no more is
# written, the sections left are "not done" and the exit code is 1.
spl_dtt_write() {
  local n item outline f did title failed="$2"
  while IFS=$'\t' read -r n item outline; do
    did="empty, nothing to translate"
    for f in title body; do
      ((failed == 0)) && [[ -f "$tmp/$n.$f" ]] || continue
      did="done"
      if [[ "$item" != title ]]; then spl_dtt_call "edit $1 $item --field $f" "$tmp/$n.$f"
      elif title="$(jq -Rsr @sh "$tmp/$n.$f")"; then spl_dtt_call "rename $1 --title=$title"
      else why="its text could not be read"; false; fi || failed=1
    done
    ((failed == 0)) || did="not done: $why"
    echo "TRANSLATE $item section $outline: $did"
  done <"$tmp/plan"
  return "$failed"
}

# spl_dtt_run <translation id>: fill, check and publish it; 1 = it stays a draft,
# and a line says why.
spl_dtt_run() {
  local same='.s | {title, rev, items}' LANG_GCT_DOC="$1" failed=0 was now
  spl_lgct_doc_read "$tmp" || { do_log "FAIL doctree-translate: the text to translate was not read"; return 1; }
  python3 -I "$PROJ_PATH/src/bash/scripts/lang-review-gct.py" --doc "$tmp/doc" --translate --out-dir "$tmp" --project "$project" \
    --endpoint "${LANG_GCT_ENDPOINT:-https://translation.googleapis.com}" 3< <(spl_lgct_header "$key" "$account") ||
    { failed=1 why="the text was not translated (see the line above)"; }
  [[ -s "$tmp/plan" ]] || { do_log "FAIL doctree-translate: nothing was translated: no list of sections was made"; return 1; }
  spl_dtt_write "$1" "$failed" || return 1
  (export ENV="$env" LANG_GCT_DOC DRY_RUN=0; do_spl_lang_review_gct) ||
    { do_log "FAIL doctree-translate: the language check did not pass (exit code $?)"; return 1; }
  mkdir "$tmp/now" && spl_lgct_doc_read "$tmp/now" &&
    was="$(jq -ecS "$same" "$tmp/doc")" && now="$(jq -ecS "$same" "$tmp/now/doc")" ||
    { do_log "FAIL doctree-translate: the source could not be compared with the text that was translated"; return 1; }
  [[ "$was" == "$now" ]] ||
    { do_log "FAIL doctree-translate: the source changed while it was translated"; return 1; }
  spl_dtt_call "translation-set $DOC $DOC_LANG state=published" || { do_log "FAIL doctree-translate: not published: $why"; return 1; }
}

do_spl_doctree_translate() (
  env="${ENV:-dev}" why="" dry=1
  [[ "${DOC:-}" =~ ^[0-9a-fA-F-]{36}$ ]] || { do_log "FATAL doctree-translate: DOC is not a document id"; return 2; }
  [[ "${DOC_LANG:-}" =~ ^[a-z]{2}$ ]] || { do_log "FATAL doctree-translate: DOC_LANG is not a two-letter language code"; return 2; }
  spl_dry_run || { (($? == 1)) || return 2; dry=0; }
  tmp="$(mktemp -d -p /tmp)" || return 2 # /tmp: do_spl_desk_doctree reads no file elsewhere
  trap 'rm -rf -- "${tmp:?}"' EXIT
  spl_dtt_source || return 2
  if ((dry)); then
    jq -er '.items[] | "TRANSLATE \(.id) section \(.outline // "" | if . == "" then "-" else . end): title \(.title | length), body \(.body | length) characters"' "$tmp/out" ||
      { do_log "FATAL doctree-translate: the sections of document $DOC are not readable"; return 2; }
    do_log "OK doctree-translate: DRY_RUN: nothing was sent or written; DRY_RUN=0 translates these into $DOC_LANG"
    return 0
  fi
  local app; app="$(basename "$PROJ_PATH")"; app="${app%-orc}"
  key="$(ENV="$env" do_gcp_sa_key_file "$APP_PATH/${app}-cnf/${app}")" && account="$(do_gcp_sa_key_email "$key")" &&
    project="$(jq -er .project_id "$key" 2>/dev/null)" ||
    { do_log "FATAL doctree-translate: no usable project SA key for $env; never the owner account"; return 2; }
  spl_dtt_call "translation-add $DOC $DOC_LANG gct" || { do_log "FATAL doctree-translate: no translation was made: $why"; return 2; }
  new="$(jq -er .doc_id "$tmp/out" 2>/dev/null)" || { do_log "FAIL doctree-translate: the hub named no new document"; return 1; }
  spl_dtt_run "$new" || { do_log "FAIL doctree-translate: the $DOC_LANG translation, document $new, stays a draft"; return 1; }
  do_log "OK doctree-translate: the $DOC_LANG translation, document $new, is checked and published"
)
