#!/usr/bin/env bash
# Merge shard artifacts into the expanded repo working tree (rsync --delete).
# A child directory of a shard that the export does not contain is removed
# and logged. Reservation folders named `new` are the exception:
#   - Parent corpus merges always exclude `new/` from the deleting rsync,
#     then overlay export/new/ without --delete (P3c) so BetMasData twins
#     update while expanded-only WIP stubs survive.
#   - Dedicated `{corpus}/new` shards merge the same way (no --delete).
#   - After all shards merge, sweep `{corpus}/new` for every touched corpus
#     and drop:
#       1. overdue stubs whose basename already exists outside `new/` under
#          the same corpus (promoted / landed), even if `{corpus}/new` was
#          not itself a shard in the manifest;
#       2. retired stubs listed in config/retired-ids.xml (or --retired-ids),
#          so older betmas-data images carrying pre-retirement `new/` stubs do
#          not resurrect them during non-deleting reservation merges. Canonical
#          directories outside `new/` are never touched here so
#          check-retired-ids.sh still catches any canonical resurrection.
# A shard directory the image no longer lists is removed by
# prune-absent-shards.sh on a full run, not here.
# Validates every shard first so a later failure cannot leave a half-merged tree.
set -euo pipefail

manifest=""
shards_in=""
repo_root=""
retired_ids=""
allow_partial=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --manifest)
      if [ "$#" -lt 2 ]; then
        echo "Missing value for --manifest" >&2
        exit 2
      fi
      manifest=$2
      shift 2
      ;;
    --shards-in)
      if [ "$#" -lt 2 ]; then
        echo "Missing value for --shards-in" >&2
        exit 2
      fi
      shards_in=$2
      shift 2
      ;;
    --repo-root)
      if [ "$#" -lt 2 ]; then
        echo "Missing value for --repo-root" >&2
        exit 2
      fi
      repo_root=$2
      shift 2
      ;;
    --retired-ids)
      if [ "$#" -lt 2 ]; then
        echo "Missing value for --retired-ids" >&2
        exit 2
      fi
      retired_ids=$2
      shift 2
      ;;
    --allow-partial)
      allow_partial=1
      shift
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [ -z "${manifest}" ] || [ -z "${shards_in}" ] || [ -z "${repo_root}" ]; then
  echo "usage: assemble-shards.sh --manifest FILE --shards-in DIR --repo-root DIR [--retired-ids FILE] [--allow-partial]" >&2
  exit 2
fi

if [ ! -f "${manifest}" ]; then
  echo "Missing shards manifest: ${manifest}" >&2
  exit 1
fi

if [ -n "${retired_ids}" ]; then
  if [ ! -f "${retired_ids}" ]; then
    echo "Missing retired-ids manifest: ${retired_ids}" >&2
    exit 1
  fi
elif [ -f "${repo_root}/config/retired-ids.xml" ]; then
  retired_ids="${repo_root}/config/retired-ids.xml"
fi

# Drop overdue reservation stubs under $1 whose basename already exists outside
# new/ under corpus root $2. Safe when $1 or $2 does not exist.
drop_overdue_new_stubs() {
  local dest_new=$1
  local corpus_root=$2
  local f base landed_tmp has_stub

  if [ ! -d "${dest_new}" ] || [ ! -d "${corpus_root}" ]; then
    return 0
  fi

  has_stub=0
  for f in "${dest_new}"/*.xml; do
    if [ -f "${f}" ]; then
      has_stub=1
      break
    fi
  done
  if [ "${has_stub}" -eq 0 ]; then
    return 0
  fi

  # One corpus walk → basename set (avoid per-stub find × tree).
  landed_tmp=$(mktemp)
  find "${corpus_root}" -type f -name '*.xml' ! -path '*/new/*' -print |
    while IFS= read -r path; do
      printf '%s\n' "${path##*/}"
    done |
    sort -u > "${landed_tmp}"

  for f in "${dest_new}"/*.xml; do
    [ -f "${f}" ] || continue
    base=$(basename "${f}")
    if grep -Fxq "${base}" "${landed_tmp}"; then
      rm -f "${f}"
      echo "dropped overdue reservation stub ${f#"${repo_root}"/} (basename landed outside new/)" >&2
    fi
  done
  rm -f "${landed_tmp}"
}

# Drop retired reservation stubs under $1 whose basename or root TEI xml:id
# is listed in retired-ids manifest $2 (NFC-normalized, URL-decoded). Only
# sweeps corpus/new; canonical directories outside new/ are untouched so
# check-retired-ids.sh still blocks any canonical resurrection.
drop_retired_new_stubs() {
  local dest_new=$1
  local retired_manifest=$2

  if [ ! -d "${dest_new}" ] || [ -z "${retired_manifest}" ] || [ ! -f "${retired_manifest}" ]; then
    return 0
  fi

  python3 - "${dest_new}" "${retired_manifest}" "${repo_root}" <<'PY'
import os
import re
import sys
import unicodedata
import urllib.parse
import xml.etree.ElementTree as ET

dest_new, manifest_path, repo_root = sys.argv[1:4]
root_tei = re.compile(
    br"<\s*(?:[\w.-]+:)?TEI\b[^>]*?\bxml:id\s*=\s*[\"']([^\"']+)[\"']",
    re.I | re.S,
)

retired = set()
tree = ET.parse(manifest_path)
for elem in tree.getroot().iter():
    tag = elem.tag
    if tag == "issued-id" or tag.endswith("}issued-id"):
        raw_id = elem.attrib.get("id", "")
        if not raw_id:
            continue
        retired.add(unicodedata.normalize("NFC", raw_id))
        decoded = urllib.parse.unquote(raw_id)
        if decoded != raw_id:
            retired.add(unicodedata.normalize("NFC", decoded))

if not retired:
    sys.exit(0)

repo_prefix = repo_root.rstrip("/") + "/"
for dirpath, _, filenames in os.walk(dest_new):
    for fn in sorted(filenames):
        if not fn.endswith(".xml"):
            continue
        full = os.path.join(dirpath, fn)
        base = unicodedata.normalize("NFC", fn[:-4])
        hit = base in retired
        if not hit:
            try:
                with open(full, "rb") as xf:
                    head = xf.read(8192)
            except OSError:
                continue
            m = root_tei.search(head)
            if m:
                xid = unicodedata.normalize("NFC", m.group(1).decode("utf-8", errors="replace"))
                hit = xid in retired
        if hit:
            os.remove(full)
            rel = full[len(repo_prefix):] if full.startswith(repo_prefix) else full
            print(f"dropped retired reservation stub {rel} (listed in retired-ids.xml)", file=sys.stderr)
PY
}

# Merge export/new → dest/new without --delete. Overdue stubs are dropped once
# per touched corpus after all shards merge.
# $1 = source new/ dir, $2 = dest new/ dir
merge_reservation_new() {
  local src_new=$1
  local dest_new=$2

  mkdir -p "${dest_new}"
  rsync -a "${src_new}/" "${dest_new}/"
  echo "merged reservation ${dest_new#"${repo_root}"/} (no --delete)" >&2
}

shard_lines=0
missing=0
present=0
while IFS= read -r rel || [ -n "${rel}" ]; do
  [ -z "${rel}" ] && continue
  shard_lines=$((shard_lines + 1))
  rel="${rel#./}"
  src="${shards_in}/${rel}"
  if [ ! -d "${src}" ]; then
    echo "Missing artifact tree for ${rel} (expected ${src})" >&2
    missing=1
    continue
  fi
  count=$(find "${src}" -type f -name '*.xml' | wc -l | tr -d ' ')
  if [ "${count}" -eq 0 ]; then
    echo "Shard ${rel} has 0 xml files; refusing rsync --delete wipe" >&2
    missing=1
    continue
  fi
  present=$((present + 1))
done < "${manifest}"

if [ "${shard_lines}" -eq 0 ]; then
  echo "Empty shards manifest: ${manifest}" >&2
  exit 1
fi

if [ "${missing}" -ne 0 ]; then
  if [ "${allow_partial}" -eq 1 ]; then
    echo "Partial assemble: ${present}/${shard_lines} shard(s) present; merging available only" >&2
  else
    echo "One or more shard artifacts missing or empty" >&2
    exit 1
  fi
fi

if [ "${present}" -eq 0 ]; then
  echo "No shard artifacts to merge" >&2
  exit 1
fi

touched_corpora_tmp=$(mktemp)

while IFS= read -r rel || [ -n "${rel}" ]; do
  [ -z "${rel}" ] && continue
  rel="${rel#./}"
  src="${shards_in}/${rel}"
  if [ ! -d "${src}" ]; then
    continue
  fi
  count=$(find "${src}" -type f -name '*.xml' | wc -l | tr -d ' ')
  if [ "${count}" -eq 0 ]; then
    continue
  fi
  dest="${repo_root}/${rel}"
  printf '%s\n' "${rel%%/*}" >> "${touched_corpora_tmp}"

  case "${rel}" in
    */new)
      # Dedicated reservation shard (P3a/c).
      merge_reservation_new "${src}" "${dest}"
      echo "merged ${rel} (${count} xml)"
      continue
      ;;
  esac

  mkdir -p "${dest}"
  # Log every child the export does not contain before rsync removes it, so
  # a shard-root deletion (only new/ survives) shows up in the run's log
  # even though it also lands in the resulting git diff.
  for existing in "${dest}"/*/; do
    [ -d "${existing}" ] || continue
    name=$(basename "${existing}")
    if [ "${name}" != "new" ] && [ ! -e "${src}/${name}" ]; then
      echo "deleting ${rel}/${name} (absent from export)" >&2
    fi
  done
  # new/ is the only expanded-only child. Every other directory the export
  # does not contain is deleted with the rest of the shard.
  rsync_args=(-a --delete --exclude="new/")
  if [ -d "${dest}/new" ] || [ -d "${src}/new" ]; then
    echo "defer reservation ${rel}/new (merge-safe overlay)" >&2
  fi
  rsync "${rsync_args[@]}" "${src}/" "${dest}/"
  if [ -d "${src}/new" ]; then
    merge_reservation_new "${src}/new" "${dest}/new"
  fi
  echo "merged ${rel} (${count} xml)"
done < "${manifest}"

while IFS= read -r corpus; do
  [ -z "${corpus}" ] && continue
  drop_overdue_new_stubs "${repo_root}/${corpus}/new" "${repo_root}/${corpus}"
  drop_retired_new_stubs "${repo_root}/${corpus}/new" "${retired_ids}"
done < <(sort -u "${touched_corpora_tmp}")
rm -f "${touched_corpora_tmp}"

find "${repo_root}" -name '__contents__.xml' -delete 2>/dev/null || true
find "${repo_root}" -name '.shard-manifest' -delete 2>/dev/null || true
