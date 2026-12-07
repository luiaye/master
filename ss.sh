#!/usr/bin/env bash
# shadowsocks-rust 一键安装/卸载脚本
#
# 安装（交互式）:
#   sudo bash install-shadowsocks-rust.sh
#   仅支持 SS2022:
#     1) 2022-blake3-aes-128-gcm
#     2) 2022-blake3-aes-256-gcm
#
# 非交互安装:
#   SS_PORT=8388 SS_METHOD=2022-blake3-aes-128-gcm \
#     sudo -E bash install-shadowsocks-rust.sh
#   或:
#   sudo bash install-shadowsocks-rust.sh install 8388
#
# 卸载:
#   sudo bash install-shadowsocks-rust.sh uninstall
#   非交互卸载: SS_FORCE_UNINSTALL=yes sudo -E bash install-shadowsocks-rust.sh uninstall

set -Eeuo pipefail
trap 'echo "脚本在第 $LINENO 行出错: $BASH_COMMAND" >&2' ERR

CONFIG_DIR=/etc/shadowsocks-rust
CONFIG_FILE="$CONFIG_DIR/config.json"
SERVICE_FILE=/etc/systemd/system/shadowsocks-rust.service
INFO_FILE="$CONFIG_DIR/node-info.txt"
DEFAULT_PORT=33388
DEFAULT_METHOD=2022-blake3-aes-256-gcm
VERSION="${SS_VERSION:-v1.25.0}"

if [[ $EUID -ne 0 ]]; then
  echo "请用 root 运行: sudo bash $0" >&2
  exit 1
fi

usage() {
  cat <<'EOF'
用法:
  sudo bash install-shadowsocks-rust.sh [install [端口]]
  sudo bash install-shadowsocks-rust.sh uninstall

环境变量:
  SS_PORT=8388
  SS_METHOD=2022-blake3-aes-128-gcm|2022-blake3-aes-256-gcm
  SS_PASSWORD=SS2022固定密钥（必须是正确长度的 Base64）
  SS_VERSION=v1.25.0
  SS_FORCE_UNINSTALL=yes

注意: 防火墙规则会按原逻辑自动放行 TCP+UDP 端口。
EOF
}

ACTION=install
PORT_ARG=""
case "${1:-}" in
  uninstall|remove|rm) ACTION=uninstall ;;
  install)
    [[ -n "${2:-}" ]] && PORT_ARG="$2"
    ;;
  "") ;;
  [0-9]*) PORT_ARG="$1" ;;
  -h|--help) usage; exit 0 ;;
  *) echo "参数错误: $1" >&2; usage >&2; exit 1 ;;
esac

read_config_value() {
  local key=$1
  local file=$2
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$file" "$key" <<'PY'
import json
import sys

path, key = sys.argv[1:]
try:
    with open(path, encoding="utf-8") as f:
        value = json.load(f).get(key, "")
    print(value)
except (OSError, ValueError, TypeError):
    pass
PY
  else
    grep -oP "\"${key}\"\s*:\s*\"\K[^\"]+" "$file" 2>/dev/null || true
  fi
}

do_uninstall() {
  local port="$DEFAULT_PORT"
  if [[ -f "$CONFIG_FILE" ]]; then
    port=$(read_config_value server_port "$CONFIG_FILE")
    [[ "$port" =~ ^[0-9]+$ ]] || port="$DEFAULT_PORT"
  fi

  if [[ ! -f "$SERVICE_FILE" && ! -f "$CONFIG_FILE" && ! -x /usr/local/bin/ssserver ]]; then
    echo "shadowsocks-rust 未安装，无需卸载"
    return 0
  fi

  if [[ -t 0 ]]; then
    read -rp "确认卸载 shadowsocks-rust 并删除配置吗? [y/N]: " confirm
    [[ "$confirm" =~ ^[Yy]$ ]] || { echo "已取消"; return 0; }
  elif [[ "${SS_FORCE_UNINSTALL:-}" != yes ]]; then
    echo "非交互环境下卸载需设置 SS_FORCE_UNINSTALL=yes" >&2
    exit 1
  fi

  echo "==> 停止并禁用服务"
  systemctl stop shadowsocks-rust 2>/dev/null || true
  systemctl disable shadowsocks-rust 2>/dev/null || true
  rm -f "$SERVICE_FILE"
  systemctl daemon-reload 2>/dev/null || true

  echo "==> 删除配置与程序"
  rm -rf "$CONFIG_DIR"
  rm -f /usr/local/bin/ssserver /usr/local/bin/ssservice /usr/local/bin/sslocal

  echo "==> 删除防火墙端口 $port 规则"
  if command -v iptables >/dev/null 2>&1; then
    while iptables -C INPUT -p tcp -m tcp --dport "$port" -j ACCEPT 2>/dev/null; do
      iptables -D INPUT -p tcp -m tcp --dport "$port" -j ACCEPT
    done
    while iptables -C INPUT -p udp -m udp --dport "$port" -j ACCEPT 2>/dev/null; do
      iptables -D INPUT -p udp -m udp --dport "$port" -j ACCEPT
    done
    command -v netfilter-persistent >/dev/null 2>&1 && netfilter-persistent save || true
  fi
  echo "====== 卸载完成 ======"
}

[[ "$ACTION" == uninstall ]] && { do_uninstall; exit 0; }

choose_method() {
  if [[ -n "${SS_METHOD:-}" ]]; then
    METHOD="$SS_METHOD"
    return
  fi
  if [[ -t 0 ]]; then
    echo "选择 SS2022 加密方式:"
    echo "  1) 2022-blake3-aes-128-gcm"
    echo "  2) 2022-blake3-aes-256-gcm (默认)"
    read -rp "请输入 [1/2, 默认 2]: " choice
    case "${choice:-2}" in
      1) METHOD=2022-blake3-aes-128-gcm ;;
      2) METHOD=2022-blake3-aes-256-gcm ;;
      *) echo "无效选择: $choice" >&2; exit 1 ;;
    esac
  else
    METHOD="$DEFAULT_METHOD"
  fi
}

choose_port() {
  if [[ -n "${SS_PORT:-}" ]]; then PORT="$SS_PORT"; return; fi
  if [[ -n "$PORT_ARG" ]]; then PORT="$PORT_ARG"; return; fi
  if [[ -t 0 ]]; then
    read -rp "请输入端口 [默认 $DEFAULT_PORT]: " input
    PORT="${input:-$DEFAULT_PORT}"
  else
    PORT="$DEFAULT_PORT"
  fi
}

validate_method() {
  case "$METHOD" in
    2022-blake3-aes-128-gcm|2022-blake3-aes-256-gcm) ;;
    *) echo "不支持的加密协议: $METHOD" >&2; exit 1 ;;
  esac
}

validate_port() {
  [[ "$PORT" =~ ^[0-9]+$ ]] && (( PORT >= 1024 && PORT <= 65535 )) || {
    echo "无效端口: $PORT，请使用 1024-65535" >&2
    exit 1
  }
}

# SS2022 要求固定长度 PSK；这里验证 Base64 解码后的实际字节数。
validate_psk() {
  local password=$1 expected=$2 tmp actual
  tmp=$(mktemp)
  # 使用 GNU coreutils 和 BusyBox 都支持的长选项，避免 -A 在部分系统不存在。
  if ! printf '%s' "$password" | base64 --decode >"$tmp" 2>/dev/null; then
    rm -f "$tmp"
    return 1
  fi
  actual=$(wc -c <"$tmp")
  rm -f "$tmp"
  [[ "$actual" -eq "$expected" ]]
}

json_write_config() {
  local destination=$1
  if ! command -v python3 >/dev/null 2>&1; then
    echo "缺少 python3，无法安全写入 JSON 配置" >&2
    exit 1
  fi
  python3 - "$destination" "$PORT" "$PASSWORD" "$METHOD" <<'PY'
import json
import sys

path, port, password, method = sys.argv[1:]
config = {
    "server": "0.0.0.0",
    "server_port": int(port),
    "password": password,
    "method": method,
    "mode": "tcp_and_udp",
    "fast_open": True,
}
with open(path, "w", encoding="utf-8") as f:
    json.dump(config, f, indent=4)
    f.write("\n")
PY
  chmod 600 "$destination"
}

choose_method
choose_port
validate_method
validate_port
echo "==> 安装配置: 端口 $PORT, 加密 $METHOD"

ARCH=$(uname -m)
case "$ARCH" in
  x86_64) TARGET=x86_64-unknown-linux-gnu ;;
  aarch64|arm64) TARGET=aarch64-unknown-linux-gnu ;;
  *) echo "不支持的架构: $ARCH" >&2; exit 1 ;;
esac

command -v curl >/dev/null 2>&1 || {
  apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl
}
command -v xz >/dev/null 2>&1 || {
  apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq xz-utils
}

FILE="shadowsocks-${VERSION}.${TARGET}.tar.xz"
URL="https://github.com/shadowsocks/shadowsocks-rust/releases/download/${VERSION}"
WORKDIR=$(mktemp -d)
cleanup() { rm -rf "$WORKDIR"; }
trap cleanup EXIT
cd "$WORKDIR"

echo "==> 下载 shadowsocks-rust ${VERSION} (${TARGET})"
curl -fsSL --retry 3 -o "$FILE" "$URL/$FILE"
curl -fsSL --retry 3 -o "$FILE.sha256" "$URL/$FILE.sha256"

echo "==> 校验 sha256"
if ! sha256sum -c "$FILE.sha256" 2>/dev/null; then
  EXPECTED=$(awk '{print $1}' "$FILE.sha256")
  ACTUAL=$(sha256sum "$FILE" | awk '{print $1}')
  [[ "$EXPECTED" == "$ACTUAL" ]] || { echo "SHA256 不匹配，停止安装" >&2; exit 1; }
fi
echo "sha256 OK"

echo "==> 安装二进制"
tar -xf "$FILE"
install -m 755 ssserver ssservice sslocal /usr/local/bin/
ssserver --version

# SS2022 密钥只能是对应长度的固定 PSK，不能把普通短密码直接当密钥。
if [[ -n "${SS_PASSWORD:-}" ]]; then
  PASSWORD="$SS_PASSWORD"
else
  PASSWORD=""
  if [[ -f "$CONFIG_FILE" ]]; then
    OLD_METHOD=$(read_config_value method "$CONFIG_FILE")
    OLD_PASSWORD=$(read_config_value password "$CONFIG_FILE")
    if [[ "$OLD_METHOD" == "$METHOD" ]] && [[ -n "$OLD_PASSWORD" ]]; then
      PASSWORD="$OLD_PASSWORD"
      echo "==> 沿用已有配置中的 SS2022 密钥"
    fi
  fi
  if [[ -z "$PASSWORD" ]]; then
    PASSWORD=$(ssservice genkey -m "$METHOD")
    echo "==> 已生成随机 SS2022 密钥"
  fi
fi

if [[ "$METHOD" == *aes-128* ]]; then
  KEY_BYTES=16
else
  KEY_BYTES=32
fi
validate_psk "$PASSWORD" "$KEY_BYTES" || {
  echo "SS_PASSWORD 无效: $METHOD 必须使用 Base64 编码的 ${KEY_BYTES} 字节密钥" >&2
  echo "请删除 SS_PASSWORD，让脚本自动生成，或使用 ssservice genkey -m $METHOD 生成" >&2
  exit 1
}

mkdir -p "$CONFIG_DIR"
echo "==> 写配置 $CONFIG_FILE"
json_write_config "$CONFIG_FILE"

USERINFO=$(printf '%s:%s' "$METHOD" "$PASSWORD" | base64 -w0 2>/dev/null | tr -d '\n' | tr '+/' '-_' | tr -d '=' || true)
if [[ -z "$USERINFO" ]]; then
  USERINFO=$(printf '%s:%s' "$METHOD" "$PASSWORD" | base64 | tr -d '\n' | tr '+/' '-_' | tr -d '=')
fi
IP=$(curl -fsSL --max-time 10 https://api.ipify.org 2>/dev/null || true)
[[ -n "$IP" ]] || IP=$(hostname -I 2>/dev/null | awk '{print $1}' || true)
[[ -n "$IP" ]] || IP='<服务器 IP>'
if [[ "$IP" == *:* ]]; then URI_IP="[$IP]"; else URI_IP="$IP"; fi

{
  echo "Shadowsocks 节点"
  echo "服务器: $IP"
  echo "端口: $PORT"
  echo "加密: $METHOD"
  echo "密码: $PASSWORD"
  echo
  echo "ss:// 链接(可直接导入客户端):"
  echo "ss://${USERINFO}@${URI_IP}:${PORT}#SS-${IP}"
} > "$INFO_FILE"
chmod 600 "$INFO_FILE"

echo "==> 写 systemd 服务并启动"
cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=Shadowsocks-rust Server
After=network.target

[Service]
Type=simple
ExecStart=/usr/local/bin/ssserver -c $CONFIG_FILE
Restart=on-failure
RestartSec=5
LimitNOFILE=32768

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable shadowsocks-rust
systemctl restart shadowsocks-rust

for _ in {1..10}; do
  systemctl is-active --quiet shadowsocks-rust && break
  sleep 1
done
systemctl is-active --quiet shadowsocks-rust || {
  echo "服务启动失败" >&2
  journalctl -u shadowsocks-rust --no-pager -n 30
  exit 1
}

# 防火墙逻辑保持原脚本行为：放行 TCP+UDP，并持久化 iptables 规则。
echo "==> 放行防火墙端口 $PORT (TCP+UDP)"
if command -v iptables >/dev/null 2>&1; then
  # 没有 REJECT 规则时，awk 正常返回空值；避免 pipefail 让脚本误退出。
  POS=$(iptables -L INPUT --line-numbers -n | awk '/REJECT/ {print $1; exit}' || true)
  POS=${POS:-1}
  iptables -C INPUT -p tcp -m tcp --dport "$PORT" -j ACCEPT 2>/dev/null || iptables -I INPUT "$POS" -p tcp -m tcp --dport "$PORT" -j ACCEPT
  iptables -C INPUT -p udp -m udp --dport "$PORT" -j ACCEPT 2>/dev/null || iptables -I INPUT "$POS" -p udp -m udp --dport "$PORT" -j ACCEPT
  echo "==> 保存防火墙规则(重启后仍有效)"
  if command -v netfilter-persistent >/dev/null 2>&1; then
    netfilter-persistent save
  else
    echo "正在安装 iptables-persistent，请稍等..."
    if timeout 300 apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq iptables-persistent; then
      netfilter-persistent save
    else
      echo "警告: iptables-persistent 安装失败，防火墙规则仅本次开机有效" >&2
    fi
  fi
else
  echo "未找到 iptables，请手动放行 $PORT 端口"
fi

echo "==> 检查监听"
ss -tlnp | grep -w "$PORT" || { echo "TCP $PORT 未监听" >&2; exit 1; }
ss -ulnp | grep -w "$PORT" || { echo "UDP $PORT 未监听" >&2; exit 1; }

echo
echo "====== 安装完成 ======"
echo "服务器: $IP"
echo "端口: $PORT"
echo "加密: $METHOD"
echo "密码: $PASSWORD"
echo
echo "ss:// 链接(可直接导入客户端):"
echo "ss://${USERINFO}@${URI_IP}:${PORT}#SS-${IP}"
echo "配置文件: $CONFIG_FILE"
echo "连接信息也已保存到: $INFO_FILE"
