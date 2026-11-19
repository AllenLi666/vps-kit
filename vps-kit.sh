#!/usr/bin/env bash
# =============================================================================
# vps-kit —— 个人 VPS 一键部署：Hysteria2（主力，抗丢包）+ AmneziaWG（备用，抗识别）
#
# 适用系统：Ubuntu 22.04 / 24.04（root 运行）
#
# 用法：
#   vps-kit install [--hy2-port 8443] [--awg-port 35281] [--down 50] [--up 10] [--no-awg] [--no-hy2]
#   vps-kit add-client  <名字>        # 为一台设备生成独立账号 + 二维码/临时订阅链接
#   vps-kit remove-client <名字>      # 吊销某台设备
#   vps-kit list                      # 列出设备
#   vps-kit status                    # 服务、端口、各设备最近握手
#   vps-kit uninstall [--purge]       # 停用并移除（--purge 连配置一起删）
#
# 本脚本不包含任何密钥/密码；所有凭据都在服务器本地随机生成。
# =============================================================================
set -euo pipefail

KIT_DIR=/etc/vps-kit
STATE=$KIT_DIR/state.env
CLIENTS=$KIT_DIR/clients.csv          # name,awg_ip,awg_pubkey（不存私钥）
HY2_DIR=/etc/hysteria
AWG_DIR=/etc/amnezia/amneziawg
AWG_CONF=$AWG_DIR/awg0.conf
AWG_NET=10.78.0
SUB_TTL=900                            # 临时订阅链接有效期（秒）

c_ok()   { printf '\033[32m%s\033[0m\n' "$*"; }
c_warn() { printf '\033[33m%s\033[0m\n' "$*"; }
die()    { printf '\033[31m错误：%s\033[0m\n' "$*" >&2; exit 1; }

need_root() { [ "$(id -u)" -eq 0 ] || die "请用 root 运行（或在前面加 sudo）"; }
load_state() { [ -f "$STATE" ] || die "还没安装，请先运行：vps-kit install"; # shellcheck disable=SC1090
  . "$STATE"; }
has_hy2() { [ "${HY2_ENABLED:-0}" = 1 ]; }
has_awg() { [ "${AWG_ENABLED:-0}" = 1 ]; }

detect_public_ip() {
  local ip
  for u in https://api.ipify.org https://ifconfig.me https://ipv4.icanhazip.com; do
    ip=$(curl -4 -fsS --max-time 6 "$u" 2>/dev/null | tr -d '[:space:]') || true
    [[ $ip =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && { echo "$ip"; return; }
  done
  ip -4 route get 1.1.1.1 | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}'
}
detect_iface() { ip -4 route show default | awk '{print $5; exit}'; }
ssh_ports() {
  local p
  p=$(ss -tlnpH 2>/dev/null | awk '/sshd/ {n=split($4,a,":"); print a[n]}' | sort -u)
  echo "${p:-22}"
}
rand_port() { echo $(( 20000 + RANDOM % 40000 )); }
valid_name() { [[ $1 =~ ^[A-Za-z0-9_-]{1,32}$ ]] || die "名字只能用字母、数字、- 和 _（最多 32 个字符）"; }

# ----------------------------------------------------------------------------- install
cmd_install() {
  need_root
  local HY2_PORT=8443 AWG_PORT DOWN=50 UP=10 WANT_HY2=1 WANT_AWG=1
  AWG_PORT=$(rand_port)
  while [ $# -gt 0 ]; do
    case $1 in
      --hy2-port) HY2_PORT=$2; shift 2;;
      --awg-port) AWG_PORT=$2; shift 2;;
      --down) DOWN=$2; shift 2;;
      --up) UP=$2; shift 2;;
      --no-hy2) WANT_HY2=0; shift;;
      --no-awg) WANT_AWG=0; shift;;
      *) die "未知参数：$1";;
    esac
  done
  [ -f "$STATE" ] && die "已经安装过了（$STATE 存在）。要加设备请用 add-client；要重装先 uninstall --purge"
  grep -qi ubuntu /etc/os-release || c_warn "提示：本脚本只在 Ubuntu 上测试过"

  echo "== 1/6 安装基础软件 =="
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq curl openssl qrencode ufw python3 iptables unattended-upgrades software-properties-common >/dev/null

  local PUBLIC_IP IFACE
  PUBLIC_IP=$(detect_public_ip); IFACE=$(detect_iface)
  [ -n "$PUBLIC_IP" ] && [ -n "$IFACE" ] || die "无法检测公网 IP 或网卡"
  echo "公网 IP：$PUBLIC_IP   出口网卡：$IFACE"

  echo "== 2/6 系统设置：IP 转发、自动安全更新 =="
  echo 'net.ipv4.ip_forward=1' > /etc/sysctl.d/99-vps-kit.conf
  sysctl -q --system
  dpkg-reconfigure -f noninteractive unattended-upgrades >/dev/null 2>&1 || true

  echo "== 3/6 防火墙（先放行 SSH，避免把自己锁在外面）=="
  for p in $(ssh_ports); do ufw allow "$p/tcp" comment 'SSH' >/dev/null; done
  [ "$WANT_HY2" = 1 ] && ufw allow "$HY2_PORT/udp" comment 'Hysteria2' >/dev/null
  if [ "$WANT_AWG" = 1 ]; then
    ufw allow "$AWG_PORT/udp" comment 'AmneziaWG' >/dev/null
    ufw route allow in on awg0 out on "$IFACE" >/dev/null
  fi
  ufw status | grep -q 'Status: active' || ufw --force enable >/dev/null

  mkdir -p "$KIT_DIR"; chmod 700 "$KIT_DIR"; touch "$CLIENTS"; chmod 600 "$CLIENTS"

  # ---- Hysteria2
  if [ "$WANT_HY2" = 1 ]; then
    echo "== 4/6 安装 Hysteria2 =="
    bash <(curl -fsSL https://get.hy2.sh/) >/dev/null
    mkdir -p "$HY2_DIR"
    [ -f $HY2_DIR/server.key ] || openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
      -keyout $HY2_DIR/server.key -out $HY2_DIR/server.crt -subj "/CN=www.bing.com" -days 3650 2>/dev/null
    cat > $HY2_DIR/config.yaml <<EOF
listen: :$HY2_PORT
tls:
  cert: $HY2_DIR/server.crt
  key: $HY2_DIR/server.key
auth:
  type: userpass
  userpass:
    _probe: $(openssl rand -hex 16)
masquerade:
  type: proxy
  proxy:
    url: https://www.bing.com
    rewriteHost: true
EOF
    chown -R hysteria:hysteria "$HY2_DIR" 2>/dev/null || true
    chmod 600 $HY2_DIR/config.yaml $HY2_DIR/server.key
    systemctl enable hysteria-server >/dev/null 2>&1
    systemctl restart hysteria-server
  else
    echo "== 4/6 跳过 Hysteria2 =="
  fi

  # ---- AmneziaWG
  local JC=0 JMIN=0 JMAX=0 S1=0 S2=0 H1=0 H2=0 H3=0 H4=0 AWG_SERVER_PUB=""
  if [ "$WANT_AWG" = 1 ]; then
    echo "== 5/6 安装 AmneziaWG（内核模块编译需要 1~3 分钟）=="
    add-apt-repository -y ppa:amnezia/ppa >/dev/null 2>&1
    apt-get update -qq
    if ! apt-get install -y -qq "linux-headers-$(uname -r)" amneziawg amneziawg-tools >/dev/null; then
      die "AmneziaWG 安装失败。常见原因是内核刚更新还没重启：请 reboot 后再运行 vps-kit install --no-hy2"
    fi
    modprobe amneziawg || die "amneziawg 内核模块加载失败，请 reboot 后重试"
    # 每台服务器随机一组伪装参数（S1+56 不能等于 S2）
    JC=$(( RANDOM % 5 + 3 )); JMIN=$(( RANDOM % 20 + 40 )); JMAX=$(( JMIN + RANDOM % 30 + 20 ))
    S1=$(( RANDOM % 60 + 15 )); S2=$(( RANDOM % 60 + 15 ))
    while [ $(( S1 + 56 )) -eq "$S2" ]; do S2=$(( RANDOM % 60 + 15 )); done
    read -r H1 H2 H3 H4 < <(shuf -i 5-2147483647 -n 4 | paste -sd" ")
    mkdir -p "$AWG_DIR"; chmod 700 "$AWG_DIR"
    ( umask 077; awg genkey > $AWG_DIR/server.key )
    AWG_SERVER_PUB=$(awg pubkey < $AWG_DIR/server.key)
    local MSS='-p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu'
    ( umask 077; cat > "$AWG_CONF" <<EOF
[Interface]
Address = $AWG_NET.1/24
ListenPort = $AWG_PORT
PrivateKey = $(cat $AWG_DIR/server.key)
MTU = 1280
Jc = $JC
Jmin = $JMIN
Jmax = $JMAX
S1 = $S1
S2 = $S2
H1 = $H1
H2 = $H2
H3 = $H3
H4 = $H4
PostUp = iptables -t nat -A POSTROUTING -s $AWG_NET.0/24 -o $IFACE -j MASQUERADE; iptables -t mangle -A FORWARD -i awg0 $MSS; iptables -t mangle -A FORWARD -o awg0 $MSS
PostDown = iptables -t nat -D POSTROUTING -s $AWG_NET.0/24 -o $IFACE -j MASQUERADE; iptables -t mangle -D FORWARD -i awg0 $MSS; iptables -t mangle -D FORWARD -o awg0 $MSS
EOF
    )
    systemctl enable awg-quick@awg0 >/dev/null 2>&1
    systemctl restart awg-quick@awg0
  else
    echo "== 5/6 跳过 AmneziaWG =="
  fi

  echo "== 6/6 保存状态 =="
  cat > "$STATE" <<EOF
PUBLIC_IP=$PUBLIC_IP
IFACE=$IFACE
HY2_ENABLED=$WANT_HY2
HY2_PORT=$HY2_PORT
HY2_SNI=www.bing.com
HY2_UP=$UP
HY2_DOWN=$DOWN
AWG_ENABLED=$WANT_AWG
AWG_PORT=$AWG_PORT
AWG_SERVER_PUB=$AWG_SERVER_PUB
JC=$JC
JMIN=$JMIN
JMAX=$JMAX
S1=$S1
S2=$S2
H1=$H1
H2=$H2
H3=$H3
H4=$H4
EOF
  chmod 600 "$STATE"
  install -m 755 "$(readlink -f "$0")" /usr/local/bin/vps-kit 2>/dev/null || true

  echo
  cmd_status
  echo
  c_ok "安装完成。下一步：为每台设备运行   vps-kit add-client <名字>   （例如 vps-kit add-client mac）"
  [ -f /var/run/reboot-required ] && c_warn "系统提示需要重启以应用更新：方便时运行 reboot，服务会自动启动。"
  true
}

# ----------------------------------------------------------------------------- add-client
next_awg_ip() {
  local used max=1 n
  used=$( { cut -d, -f2 "$CLIENTS"; awg show awg0 allowed-ips 2>/dev/null | awk '{print $2}'; } \
          | grep -oE "^$AWG_NET\.[0-9]+" | awk -F. '{print $4}' || true)
  for n in $used; do [ "$n" -gt "$max" ] && max=$n; done
  [ $(( max + 1 )) -le 254 ] || die "地址池已满"
  echo "$AWG_NET.$(( max + 1 ))"
}

serve_temp() {   # $1=目录 —— 在随机端口临时提供下载，到期自动关闭端口并删除文件
  local dir=$1 port
  port=$(rand_port)
  ufw allow "$port/tcp" comment 'vps-kit-temp-sub' >/dev/null
  setsid nohup bash -c "cd '$dir' && timeout $SUB_TTL python3 -m http.server $port --bind 0.0.0.0 >/dev/null 2>&1; ufw delete allow $port/tcp >/dev/null; rm -rf '$dir'" >/dev/null 2>&1 &
  echo "$port"
}

cmd_add_client() {
  need_root; load_state
  local NAME=${1:-}; [ -n "$NAME" ] || die "用法：vps-kit add-client <名字>"; valid_name "$NAME"
  grep -q "^$NAME," "$CLIENTS" && die "设备 $NAME 已存在。如需重新生成，先 vps-kit remove-client $NAME"

  local HY2_PW="" CK="" CP="" CIP=""
  if has_hy2; then
    HY2_PW=$(openssl rand -hex 16)
    sed -i "/^  userpass:/a\\    $NAME: $HY2_PW" $HY2_DIR/config.yaml
    systemctl restart hysteria-server
  fi
  if has_awg; then
    CIP=$(next_awg_ip)
    CK=$(awg genkey); CP=$(echo "$CK" | awg pubkey)
    awg set awg0 peer "$CP" allowed-ips "$CIP/32"
    printf '\n[Peer]\n# %s\nPublicKey = %s\nAllowedIPs = %s/32\n' "$NAME" "$CP" "$CIP" >> "$AWG_CONF"
  fi
  echo "$NAME,${CIP},${CP}" >> "$CLIENTS"

  # ---- 生成客户端配置（临时目录，到期自动删除）
  local TMP TOKEN
  TMP=$(mktemp -d /root/vps-kit-sub.XXXXXX); chmod 755 "$TMP"; touch "$TMP/index.html"
  TOKEN=$(openssl rand -hex 12)
  {
    cat <<EOF
mixed-port: 7890
mode: rule
log-level: info
ipv6: false
dns:
  enable: true
  ipv6: false
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  default-nameserver: [223.5.5.5, 119.29.29.29]
  nameserver: ['https://1.1.1.1/dns-query#PROXY']
  nameserver-policy:
    'geosite:cn,private': [223.5.5.5, 119.29.29.29]
proxies:
EOF
    has_hy2 && cat <<EOF
  - name: hy2
    type: hysteria2
    server: $PUBLIC_IP
    port: $HY2_PORT
    password: "$NAME:$HY2_PW"
    sni: $HY2_SNI
    skip-cert-verify: true
    up: "$HY2_UP Mbps"
    down: "$HY2_DOWN Mbps"
EOF
    has_awg && cat <<EOF
  - name: awg
    type: wireguard
    server: $PUBLIC_IP
    port: $AWG_PORT
    ip: $CIP
    private-key: $CK
    public-key: $AWG_SERVER_PUB
    udp: true
    mtu: 1280
    persistent-keepalive: 25
    remote-dns-resolve: true
    dns: [1.1.1.1, 1.0.0.1]
    amnezia-wg-option:
      jc: $JC
      jmin: $JMIN
      jmax: $JMAX
      s1: $S1
      s2: $S2
      h1: $H1
      h2: $H2
      h3: $H3
      h4: $H4
EOF
    local members=""
    has_hy2 && members="hy2"
    has_awg && members="${members:+$members, }awg"
    cat <<EOF
proxy-groups:
  - name: PROXY
    type: select
    proxies: [$members, DIRECT]
rules:
  - IP-CIDR,$PUBLIC_IP/32,DIRECT,no-resolve
  - GEOSITE,private,DIRECT
  - GEOIP,private,DIRECT,no-resolve
  - GEOSITE,cn,DIRECT
  - GEOIP,CN,DIRECT
  - MATCH,PROXY
EOF
  } > "$TMP/$TOKEN.yaml"

  local AWG_CLIENT_CONF=""
  if has_awg; then
    AWG_CLIENT_CONF=$(cat <<EOF
[Interface]
PrivateKey = $CK
Address = $CIP/32
DNS = 1.1.1.1, 1.0.0.1
MTU = 1280
Jc = $JC
Jmin = $JMIN
Jmax = $JMAX
S1 = $S1
S2 = $S2
H1 = $H1
H2 = $H2
H3 = $H3
H4 = $H4

[Peer]
PublicKey = $AWG_SERVER_PUB
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = $PUBLIC_IP:$AWG_PORT
PersistentKeepalive = 25
EOF
)
    printf '%s\n' "$AWG_CLIENT_CONF" > "$TMP/$TOKEN.conf"
  fi
  chmod 644 "$TMP"/*

  local PORT SUB
  PORT=$(serve_temp "$TMP")
  SUB="http://$PUBLIC_IP:$PORT/$TOKEN.yaml"
  sleep 1; clear || true

  echo "================ 设备：$NAME ================"
  echo "【A】Clash 类 App（电脑 FlClash / iPhone Clash Mi / 安卓 FlClash）：扫码或复制链接导入"
  echo "    订阅链接（$((SUB_TTL/60)) 分钟内有效，过期自动删除）："
  echo "    $SUB"
  qrencode -t ansiutf8 -m 2 "$SUB"
  if has_hy2; then
    echo "【B】Shadowrocket / Hiddify：扫这个（Hysteria2 节点）"
    qrencode -t ansiutf8 -m 2 "hysteria2://$NAME:$HY2_PW@$PUBLIC_IP:$HY2_PORT/?sni=$HY2_SNI&insecure=1#$NAME-hy2"
  fi
  if has_awg; then
    echo "【C】AmneziaWG App（备用）：扫这个；电脑版可下载 http://$PUBLIC_IP:$PORT/$TOKEN.conf 导入"
    qrencode -t ansiutf8 -m 1 "$AWG_CLIENT_CONF"
  fi
  c_warn "以上二维码/链接包含该设备的密钥：不要截图外传。导入完成后按回车清屏。"
  read -r -p "" _ || true
  clear || true
  unset CK HY2_PW AWG_CLIENT_CONF
  c_ok "设备 $NAME 已添加。服务器上不保留它的私钥；临时文件会在到期后自动删除。"
}

# ----------------------------------------------------------------------------- remove-client
cmd_remove_client() {
  need_root; load_state
  local NAME=${1:-}; [ -n "$NAME" ] || die "用法：vps-kit remove-client <名字>"; valid_name "$NAME"
  local line; line=$(grep "^$NAME," "$CLIENTS" || true)
  [ -n "$line" ] || die "找不到设备 $NAME（用 vps-kit list 查看）"
  if has_hy2; then
    sed -i "/^    $NAME: /d" $HY2_DIR/config.yaml
    systemctl restart hysteria-server
  fi
  if has_awg; then
    local CP; CP=$(echo "$line" | cut -d, -f3)
    if [ -n "$CP" ]; then
      awg set awg0 peer "$CP" remove 2>/dev/null || true
      python3 - "$AWG_CONF" "$CP" <<'PY'
import re, sys
p, key = sys.argv[1], sys.argv[2]
s = open(p).read()
blocks = re.split(r'(?=^\[Peer\])', s, flags=re.M)
open(p, 'w').write(''.join(b for b in blocks if key not in b).rstrip('\n') + '\n')
PY
    fi
  fi
  sed -i "/^$NAME,/d" "$CLIENTS"
  c_ok "设备 $NAME 已吊销，它的配置立即失效。"
}

# ----------------------------------------------------------------------------- list / status
cmd_list() {
  load_state
  if [ ! -s "$CLIENTS" ]; then echo "（还没有设备，用 vps-kit add-client <名字> 添加）"; return; fi
  printf '%-16s %-14s\n' 名字 AWG地址
  while IFS=, read -r n ip _; do printf '%-16s %-14s\n' "$n" "${ip:--}"; done < "$CLIENTS"
}

cmd_status() {
  load_state
  echo "服务器：$PUBLIC_IP   运行：$(uptime -p)"
  if has_hy2; then
    echo "Hysteria2 ：$(systemctl is-active hysteria-server)   UDP $HY2_PORT"
  fi
  if has_awg; then
    echo "AmneziaWG ：$(systemctl is-active awg-quick@awg0)   UDP $AWG_PORT"
    if [ -s "$CLIENTS" ]; then
      local now; now=$(date +%s)
      while IFS=, read -r n _ pub; do
        [ -n "$pub" ] || continue
        local t; t=$(awg show awg0 latest-handshakes 2>/dev/null | awk -v k="$pub" '$1==k{print $2}')
        if [ -n "$t" ] && [ "$t" != 0 ]; then
          printf '   %-14s 最近握手 %s 秒前\n' "$n" $(( now - t ))
        else
          printf '   %-14s 暂无握手\n' "$n"
        fi
      done < "$CLIENTS"
    fi
  fi
  if has_hy2; then
    echo "Hysteria2 最近连接："
    journalctl -u hysteria-server --no-pager -n 200 2>/dev/null | grep 'client connected' | tail -5 \
      | sed -E 's/.*"addr": "([^"]+)", "id": "([^"]+)".*/   \2  来自 \1/' || true
  fi
  [ -f /var/run/reboot-required ] && c_warn "系统提示需要重启（reboot），服务会自动恢复。"
  true
}

# ----------------------------------------------------------------------------- uninstall
cmd_uninstall() {
  need_root; load_state
  local PURGE=0; [ "${1:-}" = "--purge" ] && PURGE=1
  read -r -p "确定停用 vps-kit 的所有服务？所有设备将断开 [y/N] " a; [ "$a" = y ] || [ "$a" = Y ] || exit 0
  if has_hy2; then systemctl disable --now hysteria-server >/dev/null 2>&1 || true; ufw delete allow "$HY2_PORT/udp" >/dev/null 2>&1 || true; fi
  if has_awg; then
    systemctl disable --now awg-quick@awg0 >/dev/null 2>&1 || true
    ufw delete allow "$AWG_PORT/udp" >/dev/null 2>&1 || true
    ufw route delete allow in on awg0 out on "$IFACE" >/dev/null 2>&1 || true
  fi
  if [ "$PURGE" = 1 ]; then rm -rf "$KIT_DIR" "$HY2_DIR" "$AWG_DIR"; c_ok "已停用并删除所有配置。"
  else c_ok "已停用（配置保留在 $KIT_DIR，可手动重新启用）。"; fi
}

# ----------------------------------------------------------------------------- main
case ${1:-} in
  install)        shift; cmd_install "$@";;
  add-client)     shift; cmd_add_client "$@";;
  remove-client)  shift; cmd_remove_client "$@";;
  list)           cmd_list;;
  status)         cmd_status;;
  uninstall)      shift; cmd_uninstall "$@";;
  *) sed -n '3,15p' "$0" | sed 's/^# \{0,1\}//';;
esac
