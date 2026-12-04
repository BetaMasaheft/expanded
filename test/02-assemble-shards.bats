#!/usr/bin/env bats

SCRIPT="${BATS_TEST_DIRNAME}/../scripts/ci/assemble-shards.sh"
FIX="${BATS_TEST_DIRNAME}/fixtures/assemble"

setup() {
  REPO="${BATS_TEST_TMPDIR}/repo"
  mkdir -p "${REPO}/corpora"
  cp -a "${FIX}/repo-root/corpora/." "${REPO}/corpora/"
}

@test "merges shard and deletes stale xml" {
  run bash "$SCRIPT" \
    --manifest "${FIX}/manifest.txt" \
    --shards-in "${FIX}/shards-in" \
    --repo-root "$REPO"
  [ "$status" -eq 0 ]
  [ -f "${REPO}/corpora/new.xml" ]
  [ ! -f "${REPO}/corpora/old.xml" ]
}

@test "refuses zero-xml shard" {
  run bash "$SCRIPT" \
    --manifest "${FIX}/manifest-empty.txt" \
    --shards-in "${FIX}/shards-in-empty" \
    --repo-root "$REPO"
  [ "$status" -ne 0 ]
  [ -f "${REPO}/corpora/old.xml" ]
}

@test "refuses missing shard" {
  run bash "$SCRIPT" \
    --manifest "${FIX}/manifest-missing.txt" \
    --shards-in "${FIX}/shards-in" \
    --repo-root "$REPO"
  [ "$status" -ne 0 ]
}

@test "refuses empty manifest" {
  : > "${BATS_TEST_TMPDIR}/empty-manifest.txt"
  run bash "$SCRIPT" \
    --manifest "${BATS_TEST_TMPDIR}/empty-manifest.txt" \
    --shards-in "${FIX}/shards-in" \
    --repo-root "$REPO"
  [ "$status" -ne 0 ]
  [ -f "${REPO}/corpora/old.xml" ]
}

@test "validates all shards before any rsync" {
  # Good corpora + empty sibling: must not merge corpora before failing.
  printf '%s\n' 'corpora' 'empty' > "${BATS_TEST_TMPDIR}/mixed.txt"
  shards="${BATS_TEST_TMPDIR}/shards-mixed"
  mkdir -p "${shards}/corpora" "${shards}/empty"
  cp -a "${FIX}/shards-in/corpora/." "${shards}/corpora/"
  run bash "$SCRIPT" \
    --manifest "${BATS_TEST_TMPDIR}/mixed.txt" \
    --shards-in "$shards" \
    --repo-root "$REPO"
  [ "$status" -ne 0 ]
  [ -f "${REPO}/corpora/old.xml" ]
  [ ! -f "${REPO}/corpora/new.xml" ]
}

@test "corpus merge deletes a child directory the export does not contain" {
  REPO="${BATS_TEST_TMPDIR}/repo-iha"
  mkdir -p "${REPO}/works/IHA/works" "${REPO}/works/1-1000/works" "${REPO}/works/new"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="gone"/> ' \
    > "${REPO}/works/IHA/works/LIT0001IHA.xml"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="old"/> ' \
    > "${REPO}/works/1-1000/works/old.xml"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="stub"/>' \
    > "${REPO}/works/new/STUBkeep.xml"
  shards="${BATS_TEST_TMPDIR}/shards-works"
  mkdir -p "${shards}/works/1-1000/works"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="new"/> ' \
    > "${shards}/works/1-1000/works/new.xml"
  printf '%s\n' 'works' > "${BATS_TEST_TMPDIR}/works-corpus.txt"
  run bash "$SCRIPT" \
    --manifest "${BATS_TEST_TMPDIR}/works-corpus.txt" \
    --shards-in "$shards" \
    --repo-root "$REPO"
  [ "$status" -eq 0 ]
  [ ! -d "${REPO}/works/IHA" ]
  [ -f "${REPO}/works/1-1000/works/new.xml" ]
  [ ! -f "${REPO}/works/1-1000/works/old.xml" ]
  [ -f "${REPO}/works/new/STUBkeep.xml" ]
}

@test "corpus merge preserves authority-files/new orphan" {
  REPO="${BATS_TEST_TMPDIR}/repo-auth-new"
  mkdir -p "${REPO}/authority-files/new/authority-files" \
    "${REPO}/authority-files/ArtThemes/authority-files"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="orphan"/> ' \
    > "${REPO}/authority-files/new/authority-files/orphan.xml"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="old"/> ' \
    > "${REPO}/authority-files/ArtThemes/authority-files/old.xml"
  shards="${BATS_TEST_TMPDIR}/shards-auth"
  mkdir -p "${shards}/authority-files/ArtThemes/authority-files"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="fresh"/> ' \
    > "${shards}/authority-files/ArtThemes/authority-files/fresh.xml"
  printf '%s\n' 'authority-files' > "${BATS_TEST_TMPDIR}/auth-corpus.txt"
  run bash "$SCRIPT" \
    --manifest "${BATS_TEST_TMPDIR}/auth-corpus.txt" \
    --shards-in "$shards" \
    --repo-root "$REPO"
  [ "$status" -eq 0 ]
  [ -f "${REPO}/authority-files/new/authority-files/orphan.xml" ]
  [ -f "${REPO}/authority-files/ArtThemes/authority-files/fresh.xml" ]
  [ ! -f "${REPO}/authority-files/ArtThemes/authority-files/old.xml" ]
}

@test "allow-partial merges present shards and skips missing" {
  printf '%s\n' 'corpora' 'missing' > "${BATS_TEST_TMPDIR}/partial.txt"
  shards="${BATS_TEST_TMPDIR}/shards-partial"
  mkdir -p "${shards}/corpora"
  cp -a "${FIX}/shards-in/corpora/." "${shards}/corpora/"
  run bash "$SCRIPT" \
    --manifest "${BATS_TEST_TMPDIR}/partial.txt" \
    --shards-in "$shards" \
    --repo-root "$REPO" \
    --allow-partial
  [ "$status" -eq 0 ]
  [ -f "${REPO}/corpora/new.xml" ]
  [ ! -f "${REPO}/corpora/old.xml" ]
}

@test "corpus merge updates new/ without wiping expanded-only stubs" {
  REPO="${BATS_TEST_TMPDIR}/repo-new-protect"
  mkdir -p "${REPO}/works/new" "${REPO}/works/1-1000"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="stub"/>' \
    > "${REPO}/works/new/STUBkeep.xml"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="old"/>' \
    > "${REPO}/works/1-1000/old.xml"
  shards="${BATS_TEST_TMPDIR}/shards-works-new"
  mkdir -p "${shards}/works/new" "${shards}/works/1-1000"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="exportstub"/>' \
    > "${shards}/works/new/EXPORTONLY.xml"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="fresh"/>' \
    > "${shards}/works/1-1000/fresh.xml"
  printf '%s\n' 'works' > "${BATS_TEST_TMPDIR}/works-new.txt"
  run bash "$SCRIPT" \
    --manifest "${BATS_TEST_TMPDIR}/works-new.txt" \
    --shards-in "$shards" \
    --repo-root "$REPO"
  [ "$status" -eq 0 ]
  [ -f "${REPO}/works/new/STUBkeep.xml" ]
  [ -f "${REPO}/works/new/EXPORTONLY.xml" ]
  [ -f "${REPO}/works/1-1000/fresh.xml" ]
  [ ! -f "${REPO}/works/1-1000/old.xml" ]
}

@test "merges */new reservation shard without --delete" {
  REPO="${BATS_TEST_TMPDIR}/repo-new-shard"
  mkdir -p "${REPO}/works/new"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="stub"/>' \
    > "${REPO}/works/new/STUBkeep.xml"
  shards="${BATS_TEST_TMPDIR}/shards-new-only"
  mkdir -p "${shards}/works/new"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="fromexport"/>' \
    > "${shards}/works/new/FROMEXPORT.xml"
  printf '%s\n' 'works/new' > "${BATS_TEST_TMPDIR}/new-shard.txt"
  run bash "$SCRIPT" \
    --manifest "${BATS_TEST_TMPDIR}/new-shard.txt" \
    --shards-in "$shards" \
    --repo-root "$REPO"
  [ "$status" -eq 0 ]
  [ -f "${REPO}/works/new/STUBkeep.xml" ]
  [ -f "${REPO}/works/new/FROMEXPORT.xml" ]
}

@test "reservation merge drops overdue stub when canonical exists outside new/" {
  REPO="${BATS_TEST_TMPDIR}/repo-overdue"
  mkdir -p "${REPO}/works/new" "${REPO}/works/1-1000"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="overdue"/>' \
    > "${REPO}/works/new/OVERDUE.xml"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="landed"/>' \
    > "${REPO}/works/1-1000/OVERDUE.xml"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="wip"/>' \
    > "${REPO}/works/new/WIPONLY.xml"
  shards="${BATS_TEST_TMPDIR}/shards-overdue"
  mkdir -p "${shards}/works/new"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="freshstub"/>' \
    > "${shards}/works/new/FRESH.xml"
  printf '%s\n' 'works/new' > "${BATS_TEST_TMPDIR}/overdue.txt"
  run bash "$SCRIPT" \
    --manifest "${BATS_TEST_TMPDIR}/overdue.txt" \
    --shards-in "$shards" \
    --repo-root "$REPO"
  [ "$status" -eq 0 ]
  [ ! -f "${REPO}/works/new/OVERDUE.xml" ]
  [ -f "${REPO}/works/new/WIPONLY.xml" ]
  [ -f "${REPO}/works/new/FRESH.xml" ]
  [ -f "${REPO}/works/1-1000/OVERDUE.xml" ]
}

@test "parent corpus overlay drops overdue stub and keeps WIP" {
  REPO="${BATS_TEST_TMPDIR}/repo-parent-overdue"
  mkdir -p "${REPO}/works/new" "${REPO}/works/1-1000"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="overdue"/>' \
    > "${REPO}/works/new/OVERDUE.xml"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="landed"/>' \
    > "${REPO}/works/1-1000/OVERDUE.xml"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="wip"/>' \
    > "${REPO}/works/new/WIPONLY.xml"
  shards="${BATS_TEST_TMPDIR}/shards-parent-overdue"
  mkdir -p "${shards}/works/new" "${shards}/works/1-1000"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="exportstub"/>' \
    > "${shards}/works/new/EXPORTONLY.xml"
  # Landed twin must be in the export so --delete on the parent does not
  # remove it before the reservation overlay builds its basename index.
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="landed"/>' \
    > "${shards}/works/1-1000/OVERDUE.xml"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="fresh"/>' \
    > "${shards}/works/1-1000/fresh.xml"
  printf '%s\n' 'works' > "${BATS_TEST_TMPDIR}/parent-overdue.txt"
  run bash "$SCRIPT" \
    --manifest "${BATS_TEST_TMPDIR}/parent-overdue.txt" \
    --shards-in "$shards" \
    --repo-root "$REPO"
  [ "$status" -eq 0 ]
  [ ! -f "${REPO}/works/new/OVERDUE.xml" ]
  [ -f "${REPO}/works/new/WIPONLY.xml" ]
  [ -f "${REPO}/works/new/EXPORTONLY.xml" ]
  [ -f "${REPO}/works/1-1000/OVERDUE.xml" ]
  [ -f "${REPO}/works/1-1000/fresh.xml" ]
  [[ "$output" == *"defer reservation"* ]] || [[ "$stderr" == *"defer reservation"* ]]
}

@test "L1 shard merge drops overdue stub in corpus/new without a new shard" {
  REPO="${BATS_TEST_TMPDIR}/repo-l1-overdue"
  mkdir -p "${REPO}/manuscripts/new" "${REPO}/manuscripts/VaticanBAV/et"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="BAVet221"/>' \
    > "${REPO}/manuscripts/new/BAVet221.xml"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="WIPonly"/>' \
    > "${REPO}/manuscripts/new/WIPonly.xml"
  shards="${BATS_TEST_TMPDIR}/shards-l1-overdue"
  mkdir -p "${shards}/manuscripts/VaticanBAV/et"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="BAVet221"/>' \
    > "${shards}/manuscripts/VaticanBAV/et/BAVet221.xml"
  printf '%s\n' 'manuscripts/VaticanBAV' > "${BATS_TEST_TMPDIR}/l1-overdue.txt"
  run bash "$SCRIPT" \
    --manifest "${BATS_TEST_TMPDIR}/l1-overdue.txt" \
    --shards-in "$shards" \
    --repo-root "$REPO"
  [ "$status" -eq 0 ]
  [ ! -f "${REPO}/manuscripts/new/BAVet221.xml" ]
  [ -f "${REPO}/manuscripts/new/WIPonly.xml" ]
  [ -f "${REPO}/manuscripts/VaticanBAV/et/BAVet221.xml" ]
}

@test "post-merge sweep drops overdue stub even when new shard precedes L1 shard" {
  REPO="${BATS_TEST_TMPDIR}/repo-order-overdue"
  mkdir -p "${REPO}/manuscripts/new" "${REPO}/manuscripts/VaticanBAV/et"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="BAVet221"/>' \
    > "${REPO}/manuscripts/new/BAVet221.xml"
  shards="${BATS_TEST_TMPDIR}/shards-order-overdue"
  mkdir -p "${shards}/manuscripts/new" "${shards}/manuscripts/VaticanBAV/et"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="FRESH"/>' \
    > "${shards}/manuscripts/new/FRESH.xml"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="BAVet221"/>' \
    > "${shards}/manuscripts/VaticanBAV/et/BAVet221.xml"
  printf '%s\n%s\n' 'manuscripts/new' 'manuscripts/VaticanBAV' > "${BATS_TEST_TMPDIR}/order-overdue.txt"
  run bash "$SCRIPT" \
    --manifest "${BATS_TEST_TMPDIR}/order-overdue.txt" \
    --shards-in "$shards" \
    --repo-root "$REPO"
  [ "$status" -eq 0 ]
  [ ! -f "${REPO}/manuscripts/new/BAVet221.xml" ]
  [ -f "${REPO}/manuscripts/new/FRESH.xml" ]
  [ -f "${REPO}/manuscripts/VaticanBAV/et/BAVet221.xml" ]
}

@test "reservation shard merge drops retired stub listed in config/retired-ids.xml" {
  REPO="${BATS_TEST_TMPDIR}/repo-retired-new"
  mkdir -p "${REPO}/works/new" "${REPO}/config"
  cat > "${REPO}/config/retired-ids.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<retired-ids xmlns="https://betamasaheft.eu/betmas-id-manager">
  <issued-id id="LIT7502PrayerBE" type="works" mode="auto" state="retired"/>
</retired-ids>
EOF
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="WIPkeep"/>' \
    > "${REPO}/works/new/WIPkeep.xml"
  shards="${BATS_TEST_TMPDIR}/shards-retired-new"
  mkdir -p "${shards}/works/new"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="LIT7502PrayerBE"/>' \
    > "${shards}/works/new/LIT7502PrayerBE.xml"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="LIVEnew"/>' \
    > "${shards}/works/new/LIVEnew.xml"
  printf '%s\n' 'works/new' > "${BATS_TEST_TMPDIR}/retired-new.txt"
  run bash "$SCRIPT" \
    --manifest "${BATS_TEST_TMPDIR}/retired-new.txt" \
    --shards-in "$shards" \
    --repo-root "$REPO"
  [ "$status" -eq 0 ]
  [ ! -f "${REPO}/works/new/LIT7502PrayerBE.xml" ]
  [ -f "${REPO}/works/new/WIPkeep.xml" ]
  [ -f "${REPO}/works/new/LIVEnew.xml" ]
}

@test "parent corpus overlay drops retired stubs in new/ (nested, xml:id, URL-encoded/NFC)" {
  REPO="${BATS_TEST_TMPDIR}/repo-retired-overlay"
  mkdir -p "${REPO}/authority-files/new" "${REPO}/authority-files/ArtThemes" "${REPO}/config"
  decoded=$(printf '%b' 'PRS14070\xE1\xB8\xA4abtaMG')
  cat > "${REPO}/config/retired-ids.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<retired-ids xmlns="https://betamasaheft.eu/betmas-id-manager">
  <issued-id id="MaryMitmaq" type="authority-files" mode="manual" state="retired"/>
  <issued-id id="RETIREDxmlid" type="authority-files" mode="manual" state="retired"/>
  <issued-id id="PRS14070%E1%B8%A4abtaMG" type="persons" mode="auto" state="retired"/>
</retired-ids>
EOF
  shards="${BATS_TEST_TMPDIR}/shards-retired-overlay"
  mkdir -p "${shards}/authority-files/new/nested" "${shards}/authority-files/ArtThemes"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="MaryMitmaq"/>' \
    > "${shards}/authority-files/new/MaryMitmaq.xml"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="RETIREDxmlid"/>' \
    > "${shards}/authority-files/new/nested/RENAMED.xml"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0"/>' \
    > "${shards}/authority-files/new/${decoded}.xml"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="LIVEstub"/>' \
    > "${shards}/authority-files/new/LIVEstub.xml"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="CANON"/>' \
    > "${shards}/authority-files/ArtThemes/CANON.xml"
  printf '%s\n' 'authority-files' > "${BATS_TEST_TMPDIR}/retired-overlay.txt"
  run bash "$SCRIPT" \
    --manifest "${BATS_TEST_TMPDIR}/retired-overlay.txt" \
    --shards-in "$shards" \
    --repo-root "$REPO"
  [ "$status" -eq 0 ]
  [ ! -f "${REPO}/authority-files/new/MaryMitmaq.xml" ]
  [ ! -f "${REPO}/authority-files/new/nested/RENAMED.xml" ]
  [ ! -f "${REPO}/authority-files/new/${decoded}.xml" ]
  [ -f "${REPO}/authority-files/new/LIVEstub.xml" ]
  [ -f "${REPO}/authority-files/ArtThemes/CANON.xml" ]
}

@test "does NOT drop retired id outside new/ so check-retired-ids still catches canonical resurrection" {
  REPO="${BATS_TEST_TMPDIR}/repo-retired-canonical"
  mkdir -p "${REPO}/works/1-1000" "${REPO}/config"
  cat > "${REPO}/config/retired-ids.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<retired-ids xmlns="https://betamasaheft.eu/betmas-id-manager">
  <issued-id id="LIT9999Ghost" type="works" mode="auto" state="retired"/>
</retired-ids>
EOF
  shards="${BATS_TEST_TMPDIR}/shards-retired-canonical"
  mkdir -p "${shards}/works/1-1000"
  echo '<TEI xmlns="http://www.tei-c.org/ns/1.0" xml:id="LIT9999Ghost"/>' \
    > "${shards}/works/1-1000/LIT9999Ghost.xml"
  printf '%s\n' 'works/1-1000' > "${BATS_TEST_TMPDIR}/retired-canonical.txt"
  run bash "$SCRIPT" \
    --manifest "${BATS_TEST_TMPDIR}/retired-canonical.txt" \
    --shards-in "$shards" \
    --repo-root "$REPO"
  [ "$status" -eq 0 ]
  [ -f "${REPO}/works/1-1000/LIT9999Ghost.xml" ]
}
