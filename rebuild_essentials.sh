#!/usr/bin/env bash
# macOS counterpart of rebuild_essentials.bat (compatible with Bash 3.2).
set -Eeuo pipefail

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
	cat <<'HELP'
Usage: ./rebuild_essentials.sh [Release|Debug|RelWithDebInfo|MinSizeRel]

Rebuild AssetC, FFmpeg, Lua/Bullet, Python/Bullet, JS/Bullet, static docs,
conversion tools, and the XM player, in that order.
Stops on the first error. Release is the default configuration.
The FBX converter is built when HG_FBX_SDK is set or the SDK is found in
../deps/fbxsdk-2020.3.11.

Prerequisites: Xcode command line tools, CMake, Python 3, FABGen with QuickJS,
QuickJS 2026-06-04 sources, and FFmpeg SDK.
Autodesk FBX SDK for macOS is optional.
Python build dependencies are installed in a dedicated virtual environment.

Environment overrides:
  BUILD_ROOT            Build root (default: ../build)
  INSTALL_ROOT          Package root (default: ../install)
  BUILD_JOBS            Parallel build jobs (default: 1)
  CMAKE_GENERATOR       Ninja or Unix Makefiles by default; Xcode also supported
  FABGEN_DIR            FABGen checkout (default: ../FABGen or ../fabgen)
  PYTHON_EXE            Python 3 used to create the virtual environment
  FABGEN_VENV_DIR       Python environment (default: BUILD_ROOT/fabgen-venv)
  HG_QUICKJS_SOURCE_DIR QuickJS sources (also searched under ../deps and
                        ../.codex_tmp/quickjs)
  FFMPEG_ROOT           FFmpeg SDK (otherwise detected by rebuild_hg_ffmpeg.sh)
  HG_FBX_SDK            Autodesk FBX SDK directory (default: ../deps/fbxsdk-2020.3.11
                        if present; otherwise fbx_converter is skipped)
  FBXSDK_LIBRARY_PREFIX Directory containing FBX debug/ and release/ libraries
                        (default: HG_FBX_SDK/lib/clang)
HELP
	exit 0
fi

STEP="Preparation"
trap 'status=$?; printf "Echec: %s, code %s. Rebuild interrompu.\n" "$STEP" "$status" >&2; exit "$status"' ERR

fail() {
	printf '%s\n' "$*" >&2
	exit 1
}

[[ "$(uname -s)" == "Darwin" ]] || fail "Ce script cible macOS. Pour Windows, utilise rebuild_essentials.bat."
[[ $# -le 1 ]] || fail "Usage: $0 [Config] (voir --help)"
CONFIG="${1:-Release}"
case "$CONFIG" in
	Release|Debug|RelWithDebInfo|MinSizeRel) ;;
	*) fail "Configuration invalide: ${CONFIG} (voir --help)" ;;
esac

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
WORK_DIR="$(cd -- "${REPO_DIR}/.." && pwd)"
BUILD_ROOT="${BUILD_ROOT:-${WORK_DIR}/build}"
INSTALL_ROOT="${INSTALL_ROOT:-${WORK_DIR}/install}"
BUILD_JOBS="${BUILD_JOBS:-1}"
[[ "$BUILD_JOBS" =~ ^[1-9][0-9]*$ ]] || fail "BUILD_JOBS doit etre un entier positif."
command -v cmake >/dev/null 2>&1 || fail "CMake introuvable dans le PATH."

if [[ -z "${FABGEN_DIR:-}" ]]; then
	FABGEN_DIR="${WORK_DIR}/FABGen"
	[[ -d "$FABGEN_DIR" ]] || FABGEN_DIR="${WORK_DIR}/fabgen"
fi
[[ -f "${FABGEN_DIR}/bind.py" && -f "${FABGEN_DIR}/lang/quickjs.py" ]] || fail "FABGen avec backend QuickJS introuvable: ${FABGEN_DIR}"

if [[ -z "${HG_QUICKJS_SOURCE_DIR:-}" ]]; then
	for candidate in "${WORK_DIR}/deps/quickjs-2026-06-04" "${WORK_DIR}/.codex_tmp/quickjs/quickjs-2026-06-04"; do
		if [[ -f "${candidate}/VERSION" ]]; then
			HG_QUICKJS_SOURCE_DIR="$candidate"
			break
		fi
	done
fi
[[ -f "${HG_QUICKJS_SOURCE_DIR:-}/VERSION" ]] || fail "Definis HG_QUICKJS_SOURCE_DIR vers les sources QuickJS 2026-06-04."
FBX_ARGS=(-DHG_BUILD_FBX_CONVERTER=OFF)
TOOL_TARGETS=(assimp_converter gltf_importer gltf_exporter legacy_archive)
if [[ -z "${HG_FBX_SDK:-}" && -f "${WORK_DIR}/deps/fbxsdk-2020.3.11/include/fbxsdk.h" ]]; then
	HG_FBX_SDK="${WORK_DIR}/deps/fbxsdk-2020.3.11"
fi
if [[ -n "${HG_FBX_SDK:-}" ]]; then
	[[ -f "${HG_FBX_SDK}/include/fbxsdk.h" ]] || fail "SDK Autodesk FBX invalide: ${HG_FBX_SDK} (include/fbxsdk.h absent)."
	# FindFBXSDK.cmake otherwise searches the Windows lib/<compiler>/x64 layout.
	FBXSDK_LIBRARY_PREFIX="${FBXSDK_LIBRARY_PREFIX:-${HG_FBX_SDK}/lib/clang}"
	[[ -d "$FBXSDK_LIBRARY_PREFIX" ]] || fail "Librairies FBX introuvables: ${FBXSDK_LIBRARY_PREFIX}. Definis FBXSDK_LIBRARY_PREFIX."
	FBX_ARGS=(-DHG_BUILD_FBX_CONVERTER=ON "-DHG_FBX_SDK=${HG_FBX_SDK}" "-DFBXSDK_LIBRARY_PREFIX=${FBXSDK_LIBRARY_PREFIX}")
	TOOL_TARGETS=(assimp_converter fbx_converter gltf_importer gltf_exporter legacy_archive)
else
	echo "SDK Autodesk FBX non configure: fbx_converter sera ignore."
fi

PYTHON_EXE="${PYTHON_EXE:-python3}"
"$PYTHON_EXE" -c 'import sys; assert sys.version_info.major == 3' || fail "Python 3 introuvable. Definis PYTHON_EXE."
FABGEN_VENV_DIR="${FABGEN_VENV_DIR:-${BUILD_ROOT}/fabgen-venv}"
if [[ ! -x "${FABGEN_VENV_DIR}/bin/python" ]]; then
	"$PYTHON_EXE" -m venv "$FABGEN_VENV_DIR"
fi
PYTHON_EXE="${FABGEN_VENV_DIR}/bin/python"
if ! "$PYTHON_EXE" -c 'import setuptools, wheel, pypeg2, markdown, bs4' >/dev/null 2>&1; then
	PIP_USER=0 "$PYTHON_EXE" -m pip install --no-user setuptools wheel pypeg2 markdown beautifulsoup4
fi

if [[ -z "${CMAKE_GENERATOR:-}" ]]; then
	if command -v ninja >/dev/null 2>&1; then
		CMAKE_GENERATOR="Ninja"
	else
		CMAKE_GENERATOR="Unix Makefiles"
	fi
fi

# Reset optional products explicitly so cached settings cannot enable other builds.
COMMON_ARGS=(
	"-DCMAKE_BUILD_TYPE=${CONFIG}"
	"-DHG_FABGEN_PATH=${FABGEN_DIR}"
	"-DPython3_EXECUTABLE=${PYTHON_EXE}"
	-DHG_BUILD_CPP_SDK=OFF -DHG_BUILD_TESTS=OFF -DHG_BUILD_LAUNCHER_TESTS=OFF
	-DHG_BUILD_DOCS=OFF -DHG_BUILD_STATIC_DOCS=OFF -DHG_BUILD_DOCS_WITH_DOXYGEN=OFF
	-DHG_BUILD_HG_LUA=OFF -DHG_BUILD_HG_SQUIRREL=OFF -DHG_BUILD_HG_PYTHON=OFF
	-DHG_BUILD_HG_GO=OFF -DHG_BUILD_HG_JS=OFF -DHG_BUILD_ASSETC=OFF
	-DHG_BUILD_ASSIMP_CONVERTER=OFF -DHG_BUILD_FBX_CONVERTER=OFF
	-DHG_BUILD_GLTF_IMPORTER=OFF -DHG_BUILD_GLTF_EXPORTER=OFF
	-DHG_BUILD_LEGACY_ARCHIVE=OFF -DHG_BUILD_FFMPEG_PLUGIN=OFF
	-DHG_ENABLE_XMP_AUDIO=OFF -DHG_ENABLE_RECAST_DETOUR_API=ON
	-DHG_ENABLE_OPENVR_API=OFF -DHG_ENABLE_OPENXR_API=OFF -DHG_ENABLE_SRANIPAL_API=OFF
	-DHG_SCENE_PHYSICS_BACKEND=bullet
)

configure() {
	BUILD_DIR="${BUILD_ROOT}/$1"
	INSTALL_DIR="$2"
	shift 2
	cmake -S "$REPO_DIR" -B "$BUILD_DIR" -G "$CMAKE_GENERATOR" \
		"-DCMAKE_INSTALL_PREFIX=${INSTALL_DIR}" "${COMMON_ARGS[@]}" "$@"
}

build() {
	cmake --build "$BUILD_DIR" --config "$CONFIG" --parallel "$BUILD_JOBS" --target "$@"
}

install_components() {
	local component
	for component in "$@"; do
		cmake --install "$BUILD_DIR" --config "$CONFIG" --component "$component"
	done
}

require_file() {
	[[ -f "$1" ]] || fail "Echec: ${STEP}, package incomplet, fichier absent: $1"
}

echo "Rebuild des composantes essentielles de HARFANG (${CONFIG})."
for STEP in AssetC FFmpeg Lua/Bullet Python/Bullet JS/Bullet Documentation Tools XM-player; do
	printf '\n==== %s ====\n' "$STEP"
	case "$STEP" in
		AssetC)
			configure assetc-cmake "$INSTALL_ROOT" -DHG_BUILD_ASSETC=ON -DHG_BUILD_LEGACY_ARCHIVE=ON
			build assetc recastc bulletc legacy_archive
			install_components assetc
			require_file "${INSTALL_DIR}/assetc/assetc"
			;;
		FFmpeg)
			BUILD_DIR="${BUILD_ROOT}/ffmpeg-plugin" INSTALL_DIR="${INSTALL_ROOT}/ffmpeg-plugin" \
				FABGEN_DIR="$FABGEN_DIR" PYTHON_EXE="$PYTHON_EXE" CMAKE_GENERATOR="$CMAKE_GENERATOR" \
				CMAKE_BUILD_PARALLEL_LEVEL="$BUILD_JOBS" \
				bash "${REPO_DIR}/rebuild_hg_ffmpeg.sh" "$CONFIG"
			;;
		Lua/Bullet)
			configure lua-cmake-bullet "${INSTALL_ROOT}/lua_bullet" \
				-DHG_BUILD_HG_LUA=ON -DHG_LUA_INSTALL_DIR=hg_lua -DHG_BUILD_ASSETC=ON \
				-DHG_BUILD_LEGACY_ARCHIVE=ON -DHG_ENABLE_XMP_AUDIO=ON
			build hg_lua lua launcher assetc audio_xmp recastc legacy_archive bulletc
			install_components lua assetc legacy_archive
			require_file "${INSTALL_DIR}/hg_lua/lua"
			;;
		Python/Bullet)
			configure python-cmake "${INSTALL_ROOT}/python_bullet" \
				-DHG_BUILD_HG_PYTHON=ON -DHG_PYTHON_PIP=OFF -DHG_PYTHON_AUTO_INSTALL_WHEEL=OFF \
				-DHG_BUILD_ASSETC=ON -DHG_BUILD_LEGACY_ARCHIVE=ON -DHG_ENABLE_XMP_AUDIO=ON
			build hg_python assetc audio_xmp recastc legacy_archive bulletc
			install_components python assetc legacy_archive
			# macOS wheel tags differ from the Windows py3-none tags.
			shopt -s nullglob
			wheels=("${INSTALL_DIR}/hg_python/harfang-"*.whl)
			shopt -u nullglob
			[[ ${#wheels[@]} -gt 0 ]] || fail "Echec: wheel absente dans ${INSTALL_DIR}/hg_python."
			;;
		JS/Bullet)
			configure js-cmake-bullet "${INSTALL_ROOT}/js_bullet" \
				"-DHG_QUICKJS_SOURCE_DIR=${HG_QUICKJS_SOURCE_DIR}" -DHG_BUILD_HG_JS=ON \
				-DHG_BUILD_ASSETC=ON -DHG_BUILD_LEGACY_ARCHIVE=ON -DHG_ENABLE_XMP_AUDIO=ON
			build HarfangJs assetc audio_xmp recastc legacy_archive bulletc
			install_components quickjs assetc legacy_archive
			require_file "${INSTALL_DIR}/hgjs/hgjs"
			require_file "${INSTALL_DIR}/assetc/assetc"
			;;
		Documentation)
			configure docs-static "${INSTALL_ROOT}/documentation" -DHG_BUILD_STATIC_DOCS=ON
			build harfang_static_docs_install
			require_file "${INSTALL_DIR}/docs/harfang/index.html"
			;;
		Tools)
			configure tools-cmake "$INSTALL_ROOT" \
				"${FBX_ARGS[@]}" -DHG_BUILD_ASSIMP_CONVERTER=ON \
				-DHG_BUILD_GLTF_IMPORTER=ON -DHG_BUILD_GLTF_EXPORTER=ON -DHG_BUILD_LEGACY_ARCHIVE=ON
			build "${TOOL_TARGETS[@]}"
			install_components "${TOOL_TARGETS[@]}"
			for tool in "${TOOL_TARGETS[@]}"; do
				require_file "${INSTALL_DIR}/${tool}/${tool}"
			done
			;;
		XM-player)
			configure xm-player "$INSTALL_ROOT" \
				-DHG_BUILD_HG_LUA=ON -DHG_LUA_INSTALL_DIR=xm_player_hg_lua -DHG_ENABLE_XMP_AUDIO=ON \
				-DHG_SCENE_PHYSICS_BACKEND=none -DHG_ENABLE_RECAST_DETOUR_API=OFF
			build launcher audio_xmp
			install_components lua
			PLAYER_DIR="${INSTALL_DIR}/xm_player_hg_lua"
			mkdir -p "${PLAYER_DIR}/data" "${PLAYER_DIR}/resources/sounds"
			cp -f "${REPO_DIR}/tutorials/audio_stream_mod_xm_stereo.lua" "${PLAYER_DIR}/data/"
			cp -f "${REPO_DIR}/tutorials/resources/sounds/4-mat's madness.mod" "${PLAYER_DIR}/resources/sounds/"
			cp -f "${REPO_DIR}/tutorials/resources/sounds/4-mat_madness_license.txt" "${PLAYER_DIR}/resources/sounds/"
			printf '{\n  "entry": "audio_stream_mod_xm_stereo.lua"\n}\n' > "${PLAYER_DIR}/data/launcher.json"
			require_file "${PLAYER_DIR}/launcher"
			;;
	esac
done

printf '\nRebuild des composantes essentielles termine (%s).\nInstall: %s\n' "$CONFIG" "$INSTALL_ROOT"
if [[ -z "${HG_FBX_SDK:-}" ]]; then
	echo "fbx_converter ignore (SDK Autodesk FBX non configure)."
fi
