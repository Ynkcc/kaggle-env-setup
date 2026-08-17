#!/usr/bin/env bash
# =============================================================================
# Kaggle 环境备份脚本
# -----------------------------------------------------------------------------
# 将易失数据打包到 /kaggle/working（Kaggle 会话间保留位置），供 setup.sh 恢复。
# 备份内容：
#   1. Rust 工具链（~/.cargo, ~/.rustup）≈ 1G → rust-toolchain.tar.gz
#   2. IDE 数据（~/.codebuddy, ~/.codebuddy-server-cn）≈ 500M → ide-backup.tar.gz
#      （排除日志、缓存等可再生的内容）
#
# 用法：
#   bash backup.sh            # 全量备份
#   bash backup.sh --no-rust  # 只备份 IDE 数据
#   bash backup.sh --no-ide   # 只备份 Rust 工具链
# =============================================================================
set -uo pipefail

WORKING_DIR="${WORKING_DIR:-/kaggle/working}"
BACKUP_RUST="${WORKING_DIR}/rust-toolchain.tar.gz"
BACKUP_IDE="${WORKING_DIR}/ide-backup.tar.gz"

DO_RUST=1
DO_IDE=1
for arg in "$@"; do
  case "$arg" in
    --no-rust) DO_RUST=0 ;;
    --no-ide)  DO_IDE=0 ;;
    *) echo "未知参数: $arg"; exit 1 ;;
  esac
done

log() { echo -e "\033[1;32m[backup]\033[0m $*"; }

mkdir -p "${WORKING_DIR}"

# ---- Rust 工具链 ----
backup_rust() {
  [ "${DO_RUST}" -eq 0 ] && { log "跳过 Rust 备份"; return; }
  if [ ! -d "${HOME}/.cargo" ] && [ ! -d "${HOME}/.rustup" ]; then
    log "未发现 Rust 工具链，跳过"
    return
  fi
  log "打包 Rust 工具链 → ${BACKUP_RUST}（约 1G，耗时约 1-2 分钟）"
  tar -czf "${BACKUP_RUST}.tmp" -C "${HOME}" .cargo .rustup 2>/dev/null
  mv -f "${BACKUP_RUST}.tmp" "${BACKUP_RUST}"
  log "Rust 备份完成: $(du -h "${BACKUP_RUST}" | cut -f1)"
}

# ---- IDE 数据 ----
backup_ide() {
  [ "${DO_IDE}" -eq 0 ] && { log "跳过 IDE 备份"; return; }
  local src=()
  [ -d "${HOME}/.codebuddy" ] && src+=("${HOME}/.codebuddy")
  [ -d "${HOME}/.codebuddy-server-cn" ] && src+=("${HOME}/.codebuddy-server-cn")
  if [ "${#src[@]}" -eq 0 ]; then
    log "未发现 IDE 数据目录，跳过"
    return
  fi

  log "打包 IDE 数据 → ${BACKUP_IDE}（排除日志/缓存）"
  # 用 --exclude 排除可再生内容，保留设置、扩展、会话等
  local exclude=(
    --exclude='*.log'
    --exclude='logs'
    --exclude='Cache'
    --exclude='CachedData'
    --exclude='User/workspaceStorage'
  )
  tar -czf "${BACKUP_IDE}.tmp" "${exclude[@]}" \
    -C "${HOME}" \
    .codebuddy .codebuddy-server-cn 2>/dev/null
  mv -f "${BACKUP_IDE}.tmp" "${BACKUP_IDE}"
  log "IDE 备份完成: $(du -h "${BACKUP_IDE}" | cut -f1)"
}

log "===== 开始备份到 ${WORKING_DIR} ====="
backup_rust
backup_ide
log "===== 备份完成 ====="
log "可用空间: $(df -h "${WORKING_DIR}" | awk 'NR==2{print $4}')"
log "恢复方式: 环境重启后运行  bash ${HOME}/rust_4x8/scripts/setup.sh"
