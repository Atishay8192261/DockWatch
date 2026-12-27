#!/usr/bin/env bash
set -euo pipefail

REPO="Atishay8192261/DockWatch"
RAW_RELEASE_BASE="https://github.com/${REPO}/releases/latest/download"
NO_LAUNCH="${DOCKWATCH_NO_LAUNCH:-0}"

OS="$(uname -s)"
ARCH="$(uname -m)"

echo "Installing DockWatch (${OS} / ${ARCH})..."

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

install_cli_binary() {
    local bin_src="$1"
    local target_dir="/usr/local/bin"
    if [ ! -w "$target_dir" ]; then
        target_dir="${HOME}/.local/bin"
        mkdir -p "$target_dir"
    fi
    cp "$bin_src" "${target_dir}/dockwatch"
    chmod +x "${target_dir}/dockwatch"
    echo "✓ Installed CLI: ${target_dir}/dockwatch"
    case ":${PATH}:" in
        *":${target_dir}:"*) ;;
        *)
            echo "  Add to PATH: export PATH=\"${target_dir}:\$PATH\""
            ;;
    esac
}

if [ "$OS" = "Darwin" ]; then
    ASSET="DockWatch-macos-arm64.tar.gz"
    if [ "$ARCH" != "arm64" ]; then
        ASSET="DockWatch-macos-x86_64.tar.gz"
    fi

    if curl -fsSL "${RAW_RELEASE_BASE}/${ASSET}" -o "${TMP_DIR}/${ASSET}" 2>/dev/null; then
        tar -xzf "${TMP_DIR}/${ASSET}" -C "$TMP_DIR"
    else
        echo "No prebuilt release found for ${ARCH}; building cleanly from source..."
        if ! command -v cargo >/dev/null 2>&1 || ! command -v swift >/dev/null 2>&1; then
            echo "Please install Xcode Command Line Tools and Rust (https://rustup.rs) first."
            exit 1
        fi
        git clone --depth 1 "https://github.com/${REPO}.git" "${TMP_DIR}/src"
        cd "${TMP_DIR}/src"
        chmod +x Scripts/build_app.sh
        ./Scripts/build_app.sh
        mkdir -p "${TMP_DIR}/bundle"
        cp -R dist/DockWatch.app "${TMP_DIR}/bundle/DockWatch.app"
        cp target/release/dockwatch "${TMP_DIR}/bundle/dockwatch"
        mv "${TMP_DIR}/bundle" "${TMP_DIR}/DockWatch-macos"
    fi

    APP_SRC="$(find "$TMP_DIR" -maxdepth 3 -name "DockWatch.app" -print -quit)"
    CLI_SRC="$(find "$TMP_DIR" -maxdepth 3 -type f -name "dockwatch" -print -quit)"

    APP_DEST="/Applications/DockWatch.app"
    if [ ! -w "/Applications" ]; then
        mkdir -p "${HOME}/Applications"
        APP_DEST="${HOME}/Applications/DockWatch.app"
    fi

    if [ -n "$APP_SRC" ]; then
        pkill -x DockWatch >/dev/null 2>&1 || true
        sleep 0.3
        rm -rf "$APP_DEST"
        cp -R "$APP_SRC" "$APP_DEST"
        xattr -dr com.apple.quarantine "$APP_DEST" 2>/dev/null || true
        echo "✓ Installed Desktop App: ${APP_DEST}"
    fi

    if [ -n "$CLI_SRC" ]; then
        install_cli_binary "$CLI_SRC"
    fi

    if [ "$NO_LAUNCH" != "1" ] && [ -d "$APP_DEST" ]; then
        echo "Launching DockWatch..."
        open "$APP_DEST"
    fi
elif [ "$OS" = "Linux" ]; then
    ASSET="dockwatch-linux-x86_64.tar.gz"
    if [ "$ARCH" = "aarch64" ] || [ "$ARCH" = "arm64" ]; then
        ASSET="dockwatch-linux-aarch64.tar.gz"
    fi

    if curl -fsSL "${RAW_RELEASE_BASE}/${ASSET}" -o "${TMP_DIR}/${ASSET}" 2>/dev/null; then
        tar -xzf "${TMP_DIR}/${ASSET}" -C "$TMP_DIR"
    else
        echo "No prebuilt release found for Linux ${ARCH}; building via cargo..."
        if ! command -v cargo >/dev/null 2>&1; then
            echo "Install Rust (https://rustup.rs) first, or wait for the next release artifact."
            exit 1
        fi
        git clone --depth 1 "https://github.com/${REPO}.git" "${TMP_DIR}/src"
        cd "${TMP_DIR}/src"
        cargo build --release -p dockwatch-cli
        cp target/release/dockwatch "${TMP_DIR}/dockwatch"
    fi

    CLI_SRC="$(find "$TMP_DIR" -maxdepth 3 -type f -name "dockwatch" -print -quit)"
    install_cli_binary "$CLI_SRC"

    if [ "$NO_LAUNCH" != "1" ] && [ -t 0 ] && [ -t 1 ]; then
        exec "${HOME}/.local/bin/dockwatch" 2>/dev/null || dockwatch
    else
        echo "Run 'dockwatch' in your terminal to open the interactive dashboard!"
    fi
else
    echo "Unsupported OS '$OS'. On Windows, use:"
    echo "  irm https://raw.githubusercontent.com/${REPO}/main/install.ps1 | iex"
    exit 1
fi
