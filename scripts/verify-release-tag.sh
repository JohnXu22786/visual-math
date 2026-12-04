#!/usr/bin/env bash
set -euo pipefail

tag_name="${1:?Usage: verify-release-tag.sh <tag-name>}"
repository="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
# Publishing is authorized only for tags made with this verified release signer.
# Changing this identity requires an intentional release-policy review.
authorized_release_tagger_email="110079544+JohnXu22786@users.noreply.github.com"
authorized_release_signing_fingerprint="B462A02987C8705DD4FDC41A32F9209A2538C3DA"
script_directory="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
signer_key="${script_directory}/authorized-release-signer.asc"

tag_ref="repos/${repository}/git/ref/tags/${tag_name}"
tag_object_sha="$(gh api "$tag_ref" --jq 'if .object.type == "tag" then .object.sha else empty end')"
if [[ -z "$tag_object_sha" ]]; then
  echo "::error::Release tag '$tag_name' must be an annotated, signed tag."
  exit 1
fi

local_tag_object_sha="$(git rev-parse --verify "refs/tags/${tag_name}" 2>/dev/null || true)"
if [[ "$local_tag_object_sha" != "$tag_object_sha" ]]; then
  echo "::error::Local release tag '$tag_name' does not match the GitHub tag ref."
  exit 1
fi

tag_data="$(gh api "repos/${repository}/git/tags/${tag_object_sha}" --jq '[.verification.verified, .object.type, .object.sha, .tagger.email] | @tsv')"
IFS=$'\t' read -r verification target_type target_commit tagger_email <<< "$tag_data"
if [[ "$verification" != "true" ]]; then
  echo "::error::Release tag '$tag_name' does not have a verified signature."
  exit 1
fi
if [[ "$tagger_email" != "$authorized_release_tagger_email" ]]; then
  echo "::error::Release tag '$tag_name' is not signed by the authorized release identity."
  exit 1
fi
if [[ "$target_type" != "commit" || -z "$target_commit" ]]; then
  echo "::error::Release tag '$tag_name' does not point directly to a commit."
  exit 1
fi

if [[ ! -r "$signer_key" ]]; then
  echo "::error::The authorized release signer key is unavailable."
  exit 1
fi

temporary_directory="$(mktemp -d)"
trap 'rm -rf -- "$temporary_directory"' EXIT
gnupg_home="${temporary_directory}/gnupg"
mkdir -m 700 "$gnupg_home"
if ! gpg --batch --quiet --homedir "$gnupg_home" --import "$signer_key" >/dev/null 2>&1; then
  echo "::error::The authorized release signer key could not be loaded."
  exit 1
fi

tag_file="${temporary_directory}/tag"
signature_file="${temporary_directory}/signature.asc"
payload_file="${temporary_directory}/payload"
git cat-file tag "$local_tag_object_sha" > "$tag_file"
if ! grep -q '^-----BEGIN PGP SIGNATURE-----$' "$tag_file"; then
  echo "::error::Release tag '$tag_name' does not have a valid signature."
  exit 1
fi
sed -n '/^-----BEGIN PGP SIGNATURE-----$/,$p' "$tag_file" > "$signature_file"
sed '/^-----BEGIN PGP SIGNATURE-----$/,$d' "$tag_file" > "$payload_file"

if ! signature_status="$(gpg --batch --no-tty --homedir "$gnupg_home" --status-fd 1 --verify "$signature_file" "$payload_file" 2>/dev/null)"; then
  echo "::error::Release tag '$tag_name' does not have a valid signature."
  exit 1
fi
actual_signing_fingerprint="$(printf '%s\n' "$signature_status" | awk '$1 == "[GNUPG:]" && $2 == "VALIDSIG" { count++; fingerprint = $3 } END { if (count != 1) exit 1; print fingerprint }')"
if [[ "$actual_signing_fingerprint" != "$authorized_release_signing_fingerprint" ]]; then
  echo "::error::Release tag '$tag_name' is not signed by the authorized release key."
  exit 1
fi

checked_out_commit="$(git rev-parse HEAD)"
if [[ "$checked_out_commit" != "$target_commit" ]]; then
  echo "::error::Checked-out source does not match the verified release tag '$tag_name'."
  exit 1
fi

echo "commit=$target_commit" >> "${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"

echo "Release tag '$tag_name' has a verified signature."
