#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DEST="/Applications/KeyBox.app"
BIN_LINK="${HOME}/.local/bin/keybox"
GEMINI_SKILL_DIR="${HOME}/.gemini/config/skills/keybox"
CLAUDE_SKILL_DIR="${HOME}/.claude/skills/keybox"
CODEX_SKILL_DIR="${HOME}/.codex/skills/keybox"
AGENTS_SKILL_DIR="${HOME}/.agents/skills/keybox"

echo "==> Building KeyBox (release)..."
cd "${PROJECT_DIR}"
swift build -c release

BUILD_BIN="$(swift build -c release --show-bin-path)/KeyBox"
if [[ ! -x "${BUILD_BIN}" ]]; then
    echo "Error: built binary not found at ${BUILD_BIN}" >&2
    exit 1
fi

echo "==> Installing app bundle to ${APP_DEST}..."
rm -rf "${APP_DEST}"
mkdir -p "${APP_DEST}/Contents/MacOS" "${APP_DEST}/Contents/Resources"
cp "${BUILD_BIN}" "${APP_DEST}/Contents/MacOS/KeyBox"
cp "${PROJECT_DIR}/Resources/Info.plist" "${APP_DEST}/Contents/Info.plist"
if [[ -f "${PROJECT_DIR}/Resources/AppIcon.icns" ]]; then
    cp "${PROJECT_DIR}/Resources/AppIcon.icns" "${APP_DEST}/Contents/Resources/AppIcon.icns"
fi
if [[ -f "${PROJECT_DIR}/Resources/AppIcon.png" ]]; then
    cp "${PROJECT_DIR}/Resources/AppIcon.png" "${APP_DEST}/Contents/Resources/AppIcon.png"
fi
if [[ -f "${PROJECT_DIR}/skill/SKILL.md" ]]; then
    cp "${PROJECT_DIR}/skill/SKILL.md" "${APP_DEST}/Contents/Resources/SKILL.md"
fi
chmod 755 "${APP_DEST}/Contents/MacOS/KeyBox"

if security find-identity -v -p codesigning 2>/dev/null | grep -q '"KeyBox Local Dev"'; then
    SIGN_IDENTITY="KeyBox Local Dev"
    echo "==> Signing ${APP_DEST} with stable local identity '${SIGN_IDENTITY}'..."
else
    SIGN_IDENTITY="-"
    echo "==> Ad-hoc signing ${APP_DEST}..."
fi
codesign --force --deep --sign "${SIGN_IDENTITY}" "${APP_DEST}"
touch "${APP_DEST}"

echo "==> Linking CLI binary to ${BIN_LINK}..."
mkdir -p "$(dirname "${BIN_LINK}")"
ln -sf "${APP_DEST}/Contents/MacOS/KeyBox" "${BIN_LINK}"

echo "==> Installing Agent Skill (SKILL.md)..."
mkdir -p "${GEMINI_SKILL_DIR}"
cp "${PROJECT_DIR}/skill/SKILL.md" "${GEMINI_SKILL_DIR}/SKILL.md"

if [[ -d "${HOME}/.claude/skills" ]]; then
    mkdir -p "${CLAUDE_SKILL_DIR}"
    cp "${PROJECT_DIR}/skill/SKILL.md" "${CLAUDE_SKILL_DIR}/SKILL.md"
fi

if [[ -d "${HOME}/.codex/skills" ]]; then
    mkdir -p "${CODEX_SKILL_DIR}"
    cp "${PROJECT_DIR}/skill/SKILL.md" "${CODEX_SKILL_DIR}/SKILL.md"
fi

if [[ -d "${HOME}/.agents/skills" ]]; then
    mkdir -p "${AGENTS_SKILL_DIR}"
    cp "${PROJECT_DIR}/skill/SKILL.md" "${AGENTS_SKILL_DIR}/SKILL.md"
fi

echo ""
echo "KeyBox 安装完成："
echo "  桌面应用: ${APP_DEST}"
echo "  命令行:   ${BIN_LINK}"
echo "  Skill:    ${GEMINI_SKILL_DIR}/SKILL.md"
if [[ -d "${CLAUDE_SKILL_DIR}" ]]; then
    echo "  Skill:    ${CLAUDE_SKILL_DIR}/SKILL.md"
fi
if [[ -d "${CODEX_SKILL_DIR}" ]]; then
    echo "  Skill:    ${CODEX_SKILL_DIR}/SKILL.md"
fi
if [[ -d "${AGENTS_SKILL_DIR}" ]]; then
    echo "  Skill:    ${AGENTS_SKILL_DIR}/SKILL.md"
fi
echo ""
echo "首次使用请打开 /Applications/KeyBox.app 创建本地离线密钥库并设置主密码。"
