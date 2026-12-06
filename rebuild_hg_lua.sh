#!/usr/bin/env bash
set -euo pipefail

CONFIG="${1:-Release}"
BUILD_JOBS="${BUILD_JOBS:-2}"

if [[ ! "${BUILD_JOBS}" =~ ^[1-9][0-9]*$ ]]; then
	echo "BUILD_JOBS doit etre un entier positif: \"${BUILD_JOBS}\""
	exit 1
fi

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
WORK_DIR="$(cd -- "${REPO_DIR}/.." && pwd)"

BUILD_DIR="${BUILD_DIR:-${WORK_DIR}/build/lua-cmake}"
INSTALL_DIR="${INSTALL_DIR:-${WORK_DIR}/install/lua}"
FABGEN_VENV_DIR="${FABGEN_VENV_DIR:-${WORK_DIR}/build/fabgen-venv}"

if [[ -z "${FABGEN_DIR:-}" ]]; then
	if [[ -d "${WORK_DIR}/FABGen" ]]; then
		FABGEN_DIR="${WORK_DIR}/FABGen"
	elif [[ -d "${WORK_DIR}/fabgen" ]]; then
		FABGEN_DIR="${WORK_DIR}/fabgen"
	fi
fi

if [[ -z "${FABGEN_DIR:-}" || ! -d "${FABGEN_DIR}" ]]; then
	echo "FABGen introuvable: \"${FABGEN_DIR:-${WORK_DIR}/FABGen}\""
	echo "Clone https://github.com/astrofra/FABGen.git dans ce dossier ou adapte FABGEN_DIR dans ce script."
	exit 1
fi

if [[ -z "${PYTHON_EXE:-}" ]]; then
	if command -v python3 >/dev/null 2>&1; then
		PYTHON_EXE="$(python3 -c 'import sys; print(sys.executable)')"
	elif command -v python >/dev/null 2>&1; then
		PYTHON_EXE="$(python -c 'import sys; print(sys.executable if sys.version_info[0] >= 3 else "")' 2>/dev/null || true)"
	fi
fi

if [[ -z "${PYTHON_EXE:-}" ]]; then
	echo "Python 3 introuvable. Definis PYTHON_EXE ou installe Python 3 dans le PATH."
	exit 1
fi

BOOTSTRAP_PYTHON_EXE="${PYTHON_EXE}"
VENV_PYTHON_EXE="${FABGEN_VENV_DIR}/bin/python"

if [[ ! -x "${VENV_PYTHON_EXE}" ]]; then
	echo "[prep] Creation du venv FABGen: \"${FABGEN_VENV_DIR}\""
	"${BOOTSTRAP_PYTHON_EXE}" -m venv "${FABGEN_VENV_DIR}"
fi

if ! "${VENV_PYTHON_EXE}" -c 'import pypeg2' >/dev/null 2>&1; then
	echo "[prep] Installation de la dependance FABGen: pypeg2"
	PIP_USER=0 "${VENV_PYTHON_EXE}" -m pip install --no-user --upgrade pip
	PIP_USER=0 "${VENV_PYTHON_EXE}" -m pip install --no-user pypeg2
fi

PYTHON_EXE="${VENV_PYTHON_EXE}"

if [[ -z "${CMAKE_GENERATOR:-}" ]]; then
	if command -v ninja >/dev/null 2>&1; then
		CMAKE_GENERATOR="Ninja"
	else
		CMAKE_GENERATOR="Unix Makefiles"
	fi
fi

mkdir -p "${BUILD_DIR}"

echo "[1/2] Configuration CMake..."
cmake -S "${REPO_DIR}" -B "${BUILD_DIR}" -G "${CMAKE_GENERATOR}" \
	-DCMAKE_BUILD_TYPE="${CONFIG}" \
	-DCMAKE_INSTALL_PREFIX="${INSTALL_DIR}" \
	-DHG_LUA_INSTALL_DIR=. \
	-DHG_FABGEN_PATH="${FABGEN_DIR}" \
	-DPython3_EXECUTABLE="${PYTHON_EXE}" \
	-DHG_BUILD_HG_LUA=ON \
	-DHG_BUILD_ASSETC=ON \
	-DHG_BUILD_ASSIMP_CONVERTER=OFF \
	-DHG_BUILD_FBX_CONVERTER=OFF \
	-DHG_BUILD_GLTF_IMPORTER=OFF \
	-DHG_BUILD_GLTF_EXPORTER=OFF

echo "[2/2] Build HG Lua + AssetC (${CONFIG}, ${BUILD_JOBS} jobs)..."
cache_value() {
	local key="$1"
	grep -m1 "^${key}:" "${BUILD_DIR}/CMakeCache.txt" | cut -d= -f2- || true
}

build_targets=(hg_lua lua launcher assetc)
if [[ "$(cache_value HG_BUILD_LEGACY_ARCHIVE)" == "ON" ]]; then
	build_targets+=(legacy_archive)
fi
if [[ "$(cache_value HG_ENABLE_RECAST_DETOUR_API)" == "ON" ]]; then
	build_targets+=(recastc)
fi
if [[ "$(cache_value HG_ENABLE_BULLET3_SCENE_PHYSICS)" == "ON" ]]; then
	build_targets+=(bulletc)
fi
if [[ "$(cache_value HG_ENABLE_XMP_AUDIO)" == "ON" ]]; then
	build_targets+=(audio_xmp)
fi

cmake --build "${BUILD_DIR}" \
	--config "${CONFIG}" \
	--parallel "${BUILD_JOBS}" \
	--target "${build_targets[@]}"

echo "[2/2] Installation des composants lua et assetc..."
cmake --install "${BUILD_DIR}" --config "${CONFIG}" --component lua
cmake --install "${BUILD_DIR}" --config "${CONFIG}" --component assetc

check_install() {
	local path="$1"
	if [[ ! -e "${path}" ]]; then
		echo "Installation incomplete, fichier attendu manquant: \"${path}\""
		exit 1
	fi
}

check_install "${INSTALL_DIR}/lua"
check_install "${INSTALL_DIR}/harfang.so"
check_install "${INSTALL_DIR}/assetc/assetc"

echo
echo "HG Lua + AssetC rebuild ok."
echo "Install: \"${INSTALL_DIR}\""
echo "  - ${INSTALL_DIR}/lua"
echo "  - ${INSTALL_DIR}/harfang.so"
echo "  - ${INSTALL_DIR}/assetc/assetc"
