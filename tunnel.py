#!/usr/bin/env python3
"""
Cloudflare Tunnel SSH 穿透脚本（Kaggle 环境专用）

作用：
  1. 修复/安装 openssh-server
  2. 写入 SSH 公钥（密钥认证，禁止密码登录）
  3. 同步 Kaggle 环境变量到 /etc/profile.d 与 ~/.bashrc
  4. 启动原生 sshd
  5. 下载 cloudflared 并建立临时隧道，输出可直连域名

用法：
  python3 tunnel.py            # 正常启动隧道
  python3 tunnel.py --no-ssh   # 只起隧道，跳过 sshd 相关步骤
"""
import argparse
import os
import re
import shlex
import subprocess
import sys
import time

# 1. 填入你的公钥
public_key = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQCl+7YGvHFSUERyzSdjK6DOYOArOWwJF6r4+/PffjE6M0TrCPymQuKRNmvJU7xV17PBu3jk9PrvxbOEtpKByPCyoXC+o8SaVRRloKVape0Utin2pNIiY6zlcxdXQPcATPBcn4RvEmONj1YP5yDkpzBWA/W6w5CPaKyKHEhmLx04D06VaGSAhFcsHELBmDx7/VlaVYH1UBIuyi9EpHSVcMeEnHS1UZ9dm6Trx39zEag1whD5yhTu5xx2W/qusUyoAKMSBvIuhXINkK6i6ffOPtZAELvGqPiP2yh6sc7h8Ig/SSQ09BND8kyBriXpyJtVdUZBQKMRGq36RCiQVdqxLd6X ynk@ubuntu"

# 2. 构建纯净系统环境变量（彻底剥离 Conda 的 LD_LIBRARY_PATH）
clean_env = os.environ.copy()
clean_env.pop("LD_LIBRARY_PATH", None)
clean_env.pop("LD_PRELOAD", None)
clean_env["DEBIAN_FRONTEND"] = "noninteractive"
clean_env["NEEDRESTART_MODE"] = "a"


def setup_sshd():
    # 3. 修复损坏的 dpkg 并重新安装配置 openssh-server
    repair_and_install_cmd = (
        "apt-get update --allow-releaseinfo-change -qq && "
        "apt-get install -y -qq "
        '-o Dpkg::Options::="--force-confdef" '
        '-o Dpkg::Options::="--force-confold" '
        "openssh-server && "
        "dpkg --configure -a"
    )
    subprocess.run(repair_and_install_cmd, shell=True, env=clean_env)

    # 4. 写入公钥
    ssh_dir = os.path.expanduser("~/.ssh")
    os.makedirs(ssh_dir, exist_ok=True)
    with open(os.path.join(ssh_dir, "authorized_keys"), "w") as f:
        f.write(public_key.strip() + "\n")

    os.chmod(ssh_dir, 0o700)
    os.chmod(os.path.join(ssh_dir, "authorized_keys"), 0o600)

    # 5. 同步 Kaggle / Conda / CUDA 环境变量到系统环境，供 SSH / VS Code 自动继承
    ignore_keys = {"HOSTNAME", "HOME", "USER", "SHELL", "PWD", "_"}
    env_lines = [
        f"export {k}={shlex.quote(v)}"
        for k, v in os.environ.items()
        if k not in ignore_keys
    ]
    env_content = "\n".join(env_lines) + "\n"

    # 写入 profile.d (登录 Shell 生效)
    os.makedirs("/etc/profile.d", exist_ok=True)
    with open("/etc/profile.d/00-kaggle-env.sh", "w") as f:
        f.write(env_content)

    # 追加写入 ~/.bashrc (非登录交互 Shell 及 VS Code Terminal 生效)
    bashrc_marker = "\n# Load Kaggle environment variables"
    with open(os.path.expanduser("~/.bashrc"), "a") as f:
        f.write(
            "\n# Load Kaggle environment variables\n[ -f"
            " /etc/profile.d/00-kaggle-env.sh ] && source"
            " /etc/profile.d/00-kaggle-env.sh\n"
        )

    # 6. 使用纯净环境生成主机密钥并启动 sshd
    os.makedirs("/var/run/sshd", exist_ok=True)
    subprocess.run("ssh-keygen -A", shell=True, env=clean_env)

    # 杀掉旧的 sshd 进程避免端口占用
    subprocess.run("pkill -9 sshd", shell=True)

    # 启动原生 sshd 守护进程
    sshd_cmd = (
        "/usr/sbin/sshd -o PermitRootLogin=prohibit-password "
        "-o PubkeyAuthentication=yes "
        "-o PasswordAuthentication=no"
    )
    subprocess.run(sshd_cmd, shell=True, env=clean_env)


def start_tunnel():
    # 7. 下载 cloudflared 官方二进制
    if not os.path.exists("/usr/local/bin/cloudflared"):
        subprocess.run(
            "curl -fsSL"
            " https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64"
            " -o /usr/local/bin/cloudflared && chmod +x /usr/local/bin/cloudflared",
            shell=True,
        )

    # 8. 重启 Cloudflare Tunnel 并捕获域名
    log_file = "/tmp/cloudflared.log"
    if os.path.exists(log_file):
        os.remove(log_file)

    subprocess.run("pkill -9 cloudflared", shell=True)

    subprocess.Popen(
        ["cloudflared", "tunnel", "--url", "ssh://localhost:22", "--logfile", log_file],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )

    print("正在建立 Cloudflare 隧道...")
    domain = None
    for _ in range(30):
        time.sleep(1)
        if os.path.exists(log_file):
            with open(log_file, "r") as f:
                content = f.read()
                match = re.search(r"https://([a-zA-Z0-9-]+\.trycloudflare\.com)", content)
                if match:
                    domain = match.group(1)
                    break

    if domain:
        print("=" * 60)
        print("SSH 服务已成功启动（纯密钥认证，环境变量已同步）")
        print(f"临时连接域名: {domain}")
        print(f"终端直连命令: ssh {domain}")
        print("=" * 60)
    else:
        print("获取隧道域名超时，请检查 /tmp/cloudflared.log。")
        return 1
    return 0


def main():
    parser = argparse.ArgumentParser(description="Kaggle Cloudflare SSH 穿透")
    parser.add_argument("--no-ssh", action="store_true", help="跳过 sshd 配置，只启动隧道")
    args = parser.parse_args()

    if not args.no_ssh:
        setup_sshd()
    else:
        print("[skip] 跳过 sshd 配置，仅启动隧道")

    rc = start_tunnel()
    sys.exit(rc)


if __name__ == "__main__":
    main()
