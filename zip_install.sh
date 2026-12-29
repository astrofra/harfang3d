#!/usr/bin/env bash
# macOS counterpart of zip_install.bat (compatible with Bash 3.2).
set -euo pipefail

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
	cat <<'HELP'
Usage: ./zip_install.sh [dossier-install]

Cree une archive hg-<dossier>-macos.zip pour chaque sous-dossier
d'installation. Les archives sont ecrites dans le dossier d'installation.
Le dossier par defaut est INSTALL_ROOT, ou ../install a cote du depot.
HELP
	exit 0
fi

if [[ $# -gt 1 || "$(uname -s)" != "Darwin" ]]; then
	printf 'Usage sur macOS : %s [dossier-install]\n' "$0" >&2
	exit 1
fi

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
INSTALL_DIR="${1:-${INSTALL_ROOT:-${REPO_DIR}/../install}}"
if [[ ! -d "$INSTALL_DIR" ]]; then
	printf 'Dossier d’installation introuvable (%s).\n' "$INSTALL_DIR" >&2
	exit 1
fi
INSTALL_DIR="$(cd -- "$INSTALL_DIR" && pwd -P)"

temporary_dir=""
cleanup() {
	if [[ -n "$temporary_dir" ]]; then
		rm -f -- "${temporary_dir}/archive.zip"
		rmdir -- "$temporary_dir"
	fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

shopt -s dotglob nullglob
count=0
for directory in "$INSTALL_DIR"/*; do
	name="${directory##*/}"
	[[ -d "$directory" && ! -L "$directory" && "$name" != .zip-install.* ]] || continue
	archive="${INSTALL_DIR}/hg-${name}-macos.zip"
	if [[ -d "$archive" ]]; then
		printf 'Le chemin de l’archive est un dossier (%s).\n' "$archive" >&2
		exit 1
	fi

	printf 'Creation de %s\n' "$archive"
	temporary_dir="$(mktemp -d "${INSTALL_DIR}/.zip-install.XXXXXX")"
	/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$directory" "${temporary_dir}/archive.zip"
	mv -f -- "${temporary_dir}/archive.zip" "$archive"
	cleanup
	temporary_dir=""
	count=$((count + 1))
done

printf '\n%d archive(s) creee(s) dans %s.\n' "$count" "$INSTALL_DIR"
