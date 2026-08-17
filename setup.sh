#!/usr/bin/env bash
# =============================================================================
# Kaggle 环境一键恢复脚本
# -----------------------------------------------------------------------------
# 每次 Kaggle 环境重启后，执行本脚本即可恢复：
#   1. 项目代码（从 GitHub clone，已存在则跳过）
#   2. Rust 工具链（优先从 /kaggle/working 备份解压，否则 rustup 在线安装）
#   3. IDE 数据（.codebuddy / .codebuddy-server-cn，从备份恢复）
#   4. Cloudflare SSH 隧道（调用 scripts/tunnel.py）
#
# 用法：
#   bash setup.sh                  # 全量恢复并启动隧道
#   bash setup.sh --no-tunnel      # 恢复环境但不启动隧道
#   bash setup.sh --no-rust        # 跳过 Rust 安装
# =============================================================================
set -uo pipefail

# ---- 可配置项 --------------------------------------------------------------
GIT_REPO="https://github.com/Ynkcc/rust_4x8.git"
PROJECT_DIR="${PROJECT_DIR:-/root/rust_4x8}"
WORKING_DIR="${WORKING_DIR:-/kaggle/working}"
BACKUP_RUST="${WORKING_DIR}/rust-toolchain.tar.gz"
BACKUP_IDE="${WORKING_DIR}/ide-backup.tar.gz"
RUST_CHANNEL="${RUST_CHANNEL:-stable}"

# ---- 参数解析 ---------------------------------------------------------------
START_TUNNEL=1
INSTALL_RUST=1
for arg in "$@"; do
  case "$arg" in
    --no-tunnel) START_TUNNEL=0 ;;
    --no-rust)   INSTALL_RUST=0 ;;
    *) echo "未知参数: $arg"; exit 1 ;;
  esac
done

log()  { echo -e "\033[1;32m[setup]\033[0m $*"; }
warn() { echo -e "\033[1;33m[warn]\033[0m $*"; }

# =============================================================================
# 1. 项目代码
# =============================================================================
restore_project() {
  if [ -d "${PROJECT_DIR}/.git" ]; then
    log "项目已存在: ${PROJECT_DIR}，拉取最新代码"
    git -C "${PROJECT_DIR}" pull --ff-only || warn "git pull 失败（可能是本地未提交改动），跳过"
  else
    log "克隆项目到 ${PROJECT_DIR}"
    git clone "${GIT_REPO}" "${PROJECT_DIR}"
  fi
}

# =============================================================================
# 2. Rust 工具链
# =============================================================================
restore_rust() {
  if command -v cargo >/dev/null 2>&1 || [ -x "${HOME}/.cargo/bin/cargo" ]; then
    log "Rust 已存在: $(${HOME}/.cargo/bin/cargo --version 2>/dev/null || cargo --version)"
    return
  fi

  # 优先从备份解压
  if [ -f "${BACKUP_RUST}" ]; then
    log "从备份解压 Rust 工具链: ${BACKUP_RUST}"
    tar -xzf "${BACKUP_RUST}" -C "${HOME}"
  fi

  if [ ! -x "${HOME}/.cargo/bin/cargo" ]; then
    log "无备份，使用 rustup 在线安装 ${RUST_CHANNEL}"
    curl -fsSL https://sh.rustup.rs -o /tmp/rustup-init.sh || {
      echo "下载 rustup 失败"; exit 1; }
    sh /tmp/rustup-init.sh -y --profile default --default-toolchain "${RUST_CHANNEL}"
    rm -f /tmp/rustup-init.sh
  fi

  # 写入 PATH（供非登录 shell 使用）
  grep -q '\.cargo/env' "${HOME}/.bashrc" 2>/dev/null || \
    echo '. "$HOME/.cargo/env"' >> "${HOME}/.bashrc"
  . "${HOME}/.cargo/env"
  log "Rust 就绪: $(cargo --version)"
}

# =============================================================================
# 3. IDE 数据（.codebuddy / .codebuddy-server-cn）
# =============================================================================
restore_ide() {
  if [ -f "${BACKUP_IDE}" ]; then
    log "恢复 IDE 数据: ${BACKUP_IDE}"
    tar -xzf "${BACKUP_IDE}" -C "${HOME}"
  else
    warn "未找到 IDE 备份 ${BACKUP_IDE}，跳过（首次使用请先运行 backup.sh）"
  fi
}

# =============================================================================
# 4. 环境变量（Kaggle 环境变量持久化，供 SSH 会话继承）
# =============================================================================
export_env() {
  local ignore_keys="HOSTNAME HOME USER SHELL PWD _"
  local env_file="/etc/profile.d/00-kaggle-env.sh"
  {
    for k in $(compgen -e); do
      case " ${ignore_keys} " in
        *" $k "*) continue ;;
      esac
      echo "export ${k}=$(printf '%q' "${!k}")"
    done
  } > "${env_file}"
  chmod 644 "${env_file}"
  grep -q '00-kaggle-env.sh' "${HOME}/.bashrc" 2>/dev/null || \
    echo '[ -f /etc/profile.d/00-kaggle-env.sh ] && source /etc/profile.d/00-kaggle-env.sh' >> "${HOME}/.bashrc"
  log "环境变量已同步到 ${env_file}"
}

# =============================================================================
# 5. Cloudflare SSH 隧道
# =============================================================================
start_tunnel() {
  if [ "${START_TUNNEL}" -eq 0 ]; then
    log "已跳过隧道启动（--no-tunnel）"
    return
  fi
  log "启动 Cloudflare SSH 隧道..."
  python3 "${PROJECT_DIR}/scripts/tunnel.py"
}

# =============================================================================
main() {
  log "===== 开始恢复 Kaggle 环境 ====="
  restore_project
  if [ "${INSTALL_RUST}" -eq 1 ]; then
    restore_rust
  else
    log "已跳过 Rust 安装（--no-rust）"
  fi
  restore_ide
  export_env
  start_tunnel
  log "===== 环境恢复完成 ====="
  if [ "${START_TUNNEL}" -eq 1 ]; then
    echo "提示：连接命令见上方 tunnel.py 输出；如忘记录域名，可查看 /tmp/cloudflared.log"
  fi
}

main
