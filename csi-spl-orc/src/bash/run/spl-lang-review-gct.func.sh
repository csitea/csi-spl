#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description The language check of new WUI text through Google Cloud
# @description Translation v3 (SPL-6174; owner HUM-10 msg 36b3ff7f: "google
# @description translationd Api 's are now available - use them - better and
# @description cheaper"). It replaces the agy language review as the required
# @description check; the rule's one home is the fleet CLAUDE.md source
# @description 20-spawn-an-agent.md (Language rule).
# @description For each non-English locale file (LANG_GCT_FILES, else every
# @description one that differs from LANG_GCT_BASE; an en.json change asks
# @description every locale), the keys it adds or changes and the keys whose
# @description en source changed go through the API: a fresh en -> <lang>
# @description translation (the reference, placeholders kept as
# @description translate="no") and the written text <lang> -> en (the back
# @description translation). Mark: match = the text equals the reference after
# @description normalisation (NFC, case folded, whitespace collapsed, trailing
# @description punctuation dropped), else differs: an exact compare against a
# @description fresh translation needs no similarity threshold, and a
# @description "differs" row is for the author to read and fold in by hand.
# @description A locale string whose {placeholders} differ from its en
# @description source is a FAILURE (mark placeholder), whatever the API says.
# @description The report, one row per key, goes to
# @description LANG_GCT_OUT_DIR/<run id>.json; commit it with the locale
# @description change and put the printed line in the commit body:
# @description   Lang-review: gct <run id>
# @description which the pre-push part wui-lang-review and CI workflow 10
# @description check (csi-spl-iac check-pre-push-lang-review.func.sh).
# @description Identity: the env's project SA from its key
# @description ($HOME/.gcp/.<org>/key-<project>.json), its token minted in a
# @description throwaway CLOUDSDK_CONFIG (CLOUDSDK_AUTH_CREDENTIAL_FILE_OVERRIDE,
# @description --account = the key's client_email) and handed to the script
# @description on fd 3; never the owner account, never ~/.config/gcloud, the
# @description token in no argv, env, file or log. A refusal prints the API's
# @description status and message and the grant it needs.
# @description Doc mode (spec 202 section 6.2, SPL-7156): LANG_GCT_DOC=<id> checks
# @description one translated Qto document, not the locale files. It reads it and
# @description its source through do_spl_desk_doctree (as the desk's box user),
# @description translates each section back to the source language (match or
# @description differs) and fails a changed {placeholder}, code, link target or
# @description anchor and a section with no translation. The report (mode 0600)
# @description holds the text, so it stays out of git: default LANG_GCT_OUT_DIR
# @description <box state>/doc-lang-review. With no failure and DRY_RUN=0 the run
# @description id and the revs read are recorded on the translation, unless either
# @description text changed while the check ran (exit 3, as a refused record).
# @description Exit 0 checked, 1 a placeholder failure (report written), 2 no
# @description key, no token, or an API error (no report).
# @param ENV (optional) - whose project SA calls the API, default dev
# @param LANG_GCT_BASE (optional) - the rev the locale files are compared with, default origin/master
# @param LANG_GCT_FILES (optional) - space-separated locale files (repo-relative); default every changed one
# @param LANG_GCT_TREE (optional) - the checkout, default $APP_PATH
# @param LANG_GCT_LOCALES (optional) - the repo-relative locales dir holding en.json; default the one dir all LANG_GCT_FILES share, else csi-spl-wui/i18n/locales
# @param LANG_GCT_OUT_DIR (optional) - default <tree>/<locales dir's parent>/lang-review (csi-spl: csi-spl-wui/i18n/lang-review)
# @param LANG_GCT_ENDPOINT (optional) - default https://translation.googleapis.com; https only (http on 127.0.0.1 for tests)
# @param LANG_GCT_DOC (optional) - doc mode: the translation's document id
# @param TENANT_ID (optional) - doc mode: the document's workspace
# @param DESK_AGENT (optional) - doc mode: a seat of that desk; with DRY_RUN=0 the caller's own
# @param DRY_RUN (optional) - doc mode: 1 (default) records nothing, 0 records a passed check
# @example ENV=dev ./run -a do_spl_lang_review_gct
# @example AGENT_ID=<id> ENV=dev TENANT_ID=t1 DESK_AGENT=<id> LANG_GCT_DOC=<translation id> DRY_RUN=0 ./run -a do_spl_lang_review_gct
# @example ENV=prd LANG_GCT_FILES=csi-spl-wui/i18n/locales/fi.json ./run -a do_spl_lang_review_gct
# @example ENV=dev LANG_GCT_TREE=/opt/<org>/<repo> LANG_GCT_FILES="x-wui/i18n/locales/de.json x-wui/i18n/locales/fi.json" ./run -a do_spl_lang_review_gct
#------------------------------------------------------------------------------

# spl_lgct_header <key> <account>: "Authorization: Bearer <token>" on stdout
# (to a fd, never a variable), minted as the SA of <key> in a throwaway
# CLOUDSDK_CONFIG.
spl_lgct_header() {
  ( CLOUDSDK_CONFIG="$(umask 077; mktemp -d)" || exit 1
    trap 'rm -rf -- "${CLOUDSDK_CONFIG:?}"' EXIT
    export CLOUDSDK_CONFIG CLOUDSDK_AUTH_CREDENTIAL_FILE_OVERRIDE="$1"
    account="$2"
    gcloud auth print-access-token --account="${account}" 2> >(sed 's/^/lang-review-gct: gcloud: /' >&2) |
      sed -n 's/^\([A-Za-z0-9._-]\{20,\}\)$/Authorization: Bearer \1/p' )
}

# spl_lgct_locales <file>...: the locales dir on stdout: LANG_GCT_LOCALES,
# else the one dir every file shares, else csi-spl-wui/i18n/locales; two
# dirs and no LANG_GCT_LOCALES is a FATAL, return 2 (SPL-6208).
spl_lgct_locales() {
  local f d dir="${LANG_GCT_LOCALES:-}"
  [[ -n "$dir" ]] && { printf '%s\n' "${dir%/}"; return 0; }
  for f in "$@"; do
    d="$(dirname -- "$f")"
    [[ -z "$dir" || "$d" == "$dir" ]] && { dir="$d"; continue; }
    do_log "FATAL lang-review-gct: LANG_GCT_FILES span two locales dirs ($dir, $d); set LANG_GCT_LOCALES" >&2
    return 2
  done
  printf '%s\n' "${dir:-csi-spl-wui/i18n/locales}"
}

# spl_lgct_hub <doctree args>: one do_spl_desk_doctree verb, its answer on
# stdout. No SPOOL_DOCTREE_LOCALE: the id names the document to read.
spl_lgct_hub() {
  ENV="$env" DOCTREE_ARGS="$1" DOCTREE_IN="" SPOOL_DOCTREE_LOCALE="" do_spl_desk_doctree
}

# spl_lgct_doc_read <file>: the translation LANG_GCT_DOC and its source into
# <file> as {t, s}, read from the hidden root item down: a read with no --item
# leaves out the root, its rev and the preamble.
spl_lgct_doc_read() {
  local f="$1" p id="$LANG_GCT_DOC" root
  for p in t s; do
    spl_lgct_hub "head $id" >"$f.$p-head" 2>"$f.err" && root="$(jq -er .root "$f.$p-head")" &&
      spl_lgct_hub "read $id --item $root" >"$f.$p-read" 2>"$f.err" ||
      { do_log "FATAL lang-review-gct: cannot read document $id: $(cat "$f.err" "$f.$p"-* | tail -c 400)"; return 2; }
    id="$(jq -r '.source_doc_id // ""' "$f.$p-head")"
    [[ "$p" == s || ( -n "$id" && "$id" != "$LANG_GCT_DOC" ) ]] ||
      { do_log "FATAL lang-review-gct: $LANG_GCT_DOC is no translation; its translations: $(jq -c '[.translations[]? | {lang, doc_id}]' "$f.t-head")"; return 2; }
  done
  jq -cSs '{t: (.[0] + .[1]), s: (.[2] + .[3])} | map_values({doc_id, source_doc_id, lang, title, rev, items})' \
    "$f".{t,s}-{head,read} >"$f"
}

# spl_lgct_doc_record <doc file> <report>: record the passed check of <report>
# on the translation. 3, nothing recorded, when a second read of the documents
# is not <doc file>, or the hub refuses. A dry run stops in translation-set.
spl_lgct_doc_record() {
  local check
  spl_lgct_doc_read "$1.now" || return 3
  cmp -s "$1" "$1.now" ||
    { do_log "FAIL lang-review-gct: the text changed while the check ran; not recorded, run it again"; return 3; }
  check="$(jq -er '"\(.source_doc_id) \(.lang) check=\(.run_id):\(.rev):\(.item_rev)"' "$2")" &&
    spl_lgct_hub "translation-set $check" ||
    { do_log "FAIL lang-review-gct: the check was not recorded"; return 3; }
}

# spl_lgct_doc: doc mode, with env, key, account and project of the caller.
spl_lgct_doc() (
  spl_dry_run || (($? == 1)) || return 2
  out="${LANG_GCT_OUT_DIR:-}"
  [[ -n "$out" ]] || spl_var_app_subdir out doc-lang-review || return 2
  tmp="$(mktemp -d)" || return 2
  trap 'rm -rf -- "${tmp:?}"' EXIT
  spl_lgct_doc_read "$tmp/doc" || return 2
  (umask 077
    python3 -I "$PROJ_PATH/src/bash/scripts/lang-review-gct.py" --doc "$tmp/doc" --out-dir "$out" --project "$project" \
      --endpoint "${LANG_GCT_ENDPOINT:-https://translation.googleapis.com}") >"$tmp/o" 3< <(spl_lgct_header "$key" "$account")
  rc=$?
  cat "$tmp/o"
  ((rc != 1)) || do_log "FAIL lang-review-gct: a section fails (see the report); not recorded"
  ((rc == 0)) || return "$rc"
  spl_lgct_doc_record "$tmp/doc" "$(sed -n 's/^LANG_GCT run_id=.* report=//p' "$tmp/o")" || return
  do_log "OK lang-review-gct: document $LANG_GCT_DOC checked"
)

do_spl_lang_review_gct() {
  local env="${ENV:-dev}" tree="${LANG_GCT_TREE:-$APP_PATH}" key account project rc
  local out="${LANG_GCT_OUT_DIR:-}" files=() org_app locales
  org_app="$(basename "${PROJ_PATH:-x-orc}")"; org_app="${org_app%-orc}"
  read -r -a files <<<"${LANG_GCT_FILES:-}"
  locales="$(spl_lgct_locales "${files[@]}")" || return 2
  [[ -n "$out" ]] || out="$tree/$(dirname -- "$locales")/lang-review"
  # the env's cnf (env.gcp.gcp_project) names the project, so the key
  key="$(ENV="$env" do_gcp_sa_key_file "$APP_PATH/${org_app}-cnf/${org_app}")" ||
    { do_log "FATAL lang-review-gct: no project SA key for $env (\$HOME/.gcp/.<org>/key-<project>.json); never the owner account"; return 2; }
  account="$(do_gcp_sa_key_email "$key")" || { do_log "FATAL lang-review-gct: no client_email in the SA key of $env"; return 2; }
  project="$(jq -r '.project_id // ""' "$key" 2>/dev/null)"
  [[ -n "$project" ]] || { do_log "FATAL lang-review-gct: no project_id in the SA key of $env"; return 2; }
  [[ -z "${LANG_GCT_DOC:-}" ]] || { spl_lgct_doc; return; }
  do_log "INFO lang-review-gct: Cloud Translation v3 in $project as its project SA, base ${LANG_GCT_BASE:-origin/master}"
  python3 -I "$PROJ_PATH/src/bash/scripts/lang-review-gct.py" --tree "$tree" --locales "$locales" \
    --base "${LANG_GCT_BASE:-origin/master}" --out-dir "$out" --project "$project" \
    --endpoint "${LANG_GCT_ENDPOINT:-https://translation.googleapis.com}" "${files[@]}" \
    3< <(spl_lgct_header "$key" "$account")
  rc=$?
  case "$rc" in
    0) do_log "OK lang-review-gct: checked; commit the report with the locale change and its 'Lang-review: gct <run id>' line" ;;
    1) do_log "FAIL lang-review-gct: a placeholder differs from en (see the report)" ;;
    *) do_log "FATAL lang-review-gct: no report (see the line above)" ;;
  esac
  return "$rc"
}
