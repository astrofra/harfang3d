#!/usr/bin/env bash
# Build and package the native macOS FBX importer.
set -euo pipefail

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
	cat <<'HELP'
Usage: ./rebuild_fbx_converter.sh [Release|Debug|RelWithDebInfo|MinSizeRel]

Requires CMake, Xcode command line tools, FABGen and the Autodesk FBX SDK.
Defaults: ../deps/fbxsdk-2020.3.11, ../build/fbx-cmake, ../install/fbx_converter.
Overrides: HG_FBX_SDK, FBXSDK_LIBRARY_PREFIX, FABGEN_DIR, PYTHON_EXE,
FABGEN_VENV_DIR, BUILD_DIR, INSTALL_DIR, BUILD_JOBS, CMAKE_GENERATOR.
INSTALL_DIR is the package root (default: ../install).
HELP
	exit 0
fi

[[ "$(uname -s)" == Darwin ]] || { echo "Ce script cible macOS." >&2; exit 1; }
[[ $# -le 1 ]] || { echo "Usage: $0 [Config]" >&2; exit 1; }
CONFIG="${1:-Release}"
case "$CONFIG" in
	Release|Debug|RelWithDebInfo|MinSizeRel) ;;
	*) echo "Configuration invalide: ${CONFIG}" >&2; exit 1 ;;
esac
REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
WORK_DIR="$(cd -- "${REPO_DIR}/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-${WORK_DIR}/build/fbx-cmake}"
INSTALL_DIR="${INSTALL_DIR:-${WORK_DIR}/install}"
HG_FBX_SDK="${HG_FBX_SDK:-${WORK_DIR}/deps/fbxsdk-2020.3.11}"
FABGEN_DIR="${FABGEN_DIR:-${WORK_DIR}/FABGen}"
FABGEN_VENV_DIR="${FABGEN_VENV_DIR:-${WORK_DIR}/build/fabgen-venv}"
BUILD_JOBS="${BUILD_JOBS:-4}"
[[ "$BUILD_JOBS" =~ ^[1-9][0-9]*$ ]] || { echo "BUILD_JOBS doit etre un entier positif." >&2; exit 1; }
[[ -f "${HG_FBX_SDK}/include/fbxsdk.h" ]] || { echo "SDK FBX introuvable: ${HG_FBX_SDK}" >&2; exit 1; }
[[ -f "${FABGEN_DIR}/bind.py" ]] || { echo "FABGen introuvable: ${FABGEN_DIR}" >&2; exit 1; }

if [[ ! -x "${FABGEN_VENV_DIR}/bin/python" ]]; then
	"${PYTHON_EXE:-python3}" -m venv "$FABGEN_VENV_DIR"
fi
PYTHON_EXE="${PYTHON_EXE:-${FABGEN_VENV_DIR}/bin/python}"
if ! "$PYTHON_EXE" -c 'import pypeg2' >/dev/null 2>&1; then
	PIP_USER=0 "$PYTHON_EXE" -m pip install --no-user pypeg2
fi
if [[ -z "${CMAKE_GENERATOR:-}" ]]; then
	if command -v ninja >/dev/null 2>&1; then CMAKE_GENERATOR=Ninja; else CMAKE_GENERATOR="Unix Makefiles"; fi
fi

cmake -S "$REPO_DIR" -B "$BUILD_DIR" -G "$CMAKE_GENERATOR" \
	"-DCMAKE_BUILD_TYPE=${CONFIG}" "-DCMAKE_INSTALL_PREFIX=${INSTALL_DIR}" \
	"-DHG_FBX_SDK=${HG_FBX_SDK}" \
	"-DFBXSDK_LIBRARY_PREFIX=${FBXSDK_LIBRARY_PREFIX:-${HG_FBX_SDK}/lib/clang}" \
	"-DHG_FABGEN_PATH=${FABGEN_DIR}" "-DPython3_EXECUTABLE=${PYTHON_EXE}" \
	-DHG_BUILD_FBX_CONVERTER=ON -DHG_BUILD_ASSIMP_CONVERTER=OFF \
	-DHG_BUILD_GLTF_IMPORTER=OFF -DHG_BUILD_GLTF_EXPORTER=OFF \
	-DHG_BUILD_ASSETC=OFF -DHG_BUILD_LEGACY_ARCHIVE=OFF -DHG_BUILD_FFMPEG_PLUGIN=OFF \
	-DHG_BUILD_HG_LUA=OFF -DHG_BUILD_HG_PYTHON=OFF -DHG_BUILD_HG_JS=OFF \
	-DHG_BUILD_HG_SQUIRREL=OFF -DHG_BUILD_HG_GO=OFF \
	-DHG_BUILD_CPP_SDK=OFF -DHG_BUILD_TESTS=OFF -DHG_BUILD_LAUNCHER_TESTS=OFF \
	-DHG_BUILD_DOCS=OFF -DHG_BUILD_STATIC_DOCS=OFF -DHG_ENABLE_XMP_AUDIO=OFF \
	-DHG_SCENE_PHYSICS_BACKEND=bullet
cmake --build "$BUILD_DIR" --config "$CONFIG" --target fbx_converter --parallel "$BUILD_JOBS"
cmake --install "$BUILD_DIR" --config "$CONFIG" --component fbx_converter
[[ -x "${INSTALL_DIR}/fbx_converter/fbx_converter" ]] || { echo "Package FBX incomplet." >&2; exit 1; }
echo "FBX converter rebuild ok: ${INSTALL_DIR}/fbx_converter/fbx_converter"
