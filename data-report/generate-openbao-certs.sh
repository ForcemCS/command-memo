#!/usr/bin/env bash

set -Eeuo pipefail
umask 077

# ============================================================
# 可修改配置
# ============================================================

OUTPUT_DIR="${OUTPUT_DIR:-./openbao-pki}"

COUNTRY="${COUNTRY:-CN}"
ORGANIZATION="${ORGANIZATION:-My Game Company}"
ORGANIZATIONAL_UNIT="${ORGANIZATIONAL_UNIT:-Security}"

NAMESPACE="${NAMESPACE:-openbao}"

# Helm Release/StatefulSet 通常为 openbao
SERVICE_NAME="${SERVICE_NAME:-openbao}"

# Helm Chart 创建的 Headless Service
INTERNAL_SERVICE_NAME="${INTERNAL_SERVICE_NAME:-openbao-internal}"

ACTIVE_SERVICE_NAME="${ACTIVE_SERVICE_NAME:-openbao-active}"
STANDBY_SERVICE_NAME="${STANDBY_SERVICE_NAME:-openbao-standby}"

CLUSTER_DOMAIN="${CLUSTER_DOMAIN:-cluster.local}"
OPENBAO_REPLICAS="${OPENBAO_REPLICAS:-3}"

ROOT_CA_DAYS="${ROOT_CA_DAYS:-3650}"
INTERMEDIATE_CA_DAYS="${INTERMEDIATE_CA_DAYS:-1825}"
SERVER_CERT_DAYS="${SERVER_CERT_DAYS:-825}"

ROOT_CA_COMMON_NAME="${ROOT_CA_COMMON_NAME:-${ORGANIZATION} OpenBao Root CA}"
INTERMEDIATE_CA_COMMON_NAME="${INTERMEDIATE_CA_COMMON_NAME:-${ORGANIZATION} OpenBao Intermediate CA}"

# 是否自动创建 Kubernetes Secret：
# true  = 生成后自动创建或更新 Secret
# false = 只生成证书文件
CREATE_K8S_SECRET="${CREATE_K8S_SECRET:-false}"

K8S_SECRET_NAME="${K8S_SECRET_NAME:-openbao-tls}"

# 可选的额外域名，多个域名用空格分隔
# 例如：
# EXTRA_DNS_NAMES="openbao.example.com bao.internal.example.com"
EXTRA_DNS_NAMES="${EXTRA_DNS_NAMES:-}"

# 可选的额外 IP，多个 IP 用空格分隔
# 例如：
# EXTRA_IP_ADDRESSES="10.10.20.50 192.168.10.100"
EXTRA_IP_ADDRESSES="${EXTRA_IP_ADDRESSES:-}"

# ============================================================
# 文件路径
# ============================================================

ROOT_DIR="${OUTPUT_DIR}/root"
INTERMEDIATE_DIR="${OUTPUT_DIR}/intermediate"
SERVER_DIR="${OUTPUT_DIR}/server"

ROOT_KEY="${ROOT_DIR}/openbao-root-ca.key"
ROOT_CERT="${ROOT_DIR}/openbao-root-ca.crt"

INTERMEDIATE_KEY="${INTERMEDIATE_DIR}/openbao-intermediate-ca.key"
INTERMEDIATE_CSR="${INTERMEDIATE_DIR}/openbao-intermediate-ca.csr"
INTERMEDIATE_CERT="${INTERMEDIATE_DIR}/openbao-intermediate-ca.crt"

SERVER_KEY="${SERVER_DIR}/openbao-server.key"
SERVER_CSR="${SERVER_DIR}/openbao-server.csr"
SERVER_CERT="${SERVER_DIR}/openbao-server.crt"

CA_CHAIN="${SERVER_DIR}/openbao-ca-chain.crt"
SERVER_FULLCHAIN="${SERVER_DIR}/openbao-server-fullchain.crt"

ROOT_CONFIG="${ROOT_DIR}/root-ca.cnf"
INTERMEDIATE_CONFIG="${INTERMEDIATE_DIR}/intermediate-ca.cnf"
INTERMEDIATE_EXT="${INTERMEDIATE_DIR}/intermediate-ca-ext.cnf"
SERVER_CONFIG="${SERVER_DIR}/openbao-server.cnf"

# ============================================================
# 工具函数
# ============================================================

log() {
    printf '\n\033[1;32m[INFO]\033[0m %s\n' "$*"
}

warn() {
    printf '\n\033[1;33m[WARN]\033[0m %s\n' "$*" >&2
}

die() {
    printf '\n\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2
    exit 1
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || die "找不到命令：$1"
}

on_error() {
    local exit_code=$?

    if [[ "${exit_code}" -ne 0 ]]; then
        printf '\n\033[1;31m证书生成失败，退出码：%s\033[0m\n' \
            "${exit_code}" >&2
    fi
}

trap on_error EXIT

# ============================================================
# 前置检查
# ============================================================

require_command openssl

if [[ "${CREATE_K8S_SECRET}" == "true" ]]; then
    require_command kubectl
fi

if [[ ! "${OPENBAO_REPLICAS}" =~ ^[1-9][0-9]*$ ]]; then
    die "OPENBAO_REPLICAS 必须是正整数"
fi

if [[ -e "${OUTPUT_DIR}" ]]; then
    die "输出目录已经存在：${OUTPUT_DIR}

为避免覆盖已有 CA，请先备份或删除：

  mv '${OUTPUT_DIR}' '${OUTPUT_DIR}-backup-\$(date +%Y%m%d-%H%M%S)'

或者：

  rm -rf '${OUTPUT_DIR}'"
fi

# ============================================================
# 创建目录
# ============================================================

log "创建 PKI 目录"

mkdir -p \
    "${ROOT_DIR}" \
    "${INTERMEDIATE_DIR}" \
    "${SERVER_DIR}"

chmod 700 \
    "${OUTPUT_DIR}" \
    "${ROOT_DIR}" \
    "${INTERMEDIATE_DIR}" \
    "${SERVER_DIR}"

# ============================================================
# 根 CA 配置
# ============================================================

log "生成根 CA 配置"

cat > "${ROOT_CONFIG}" <<EOF
[ req ]
default_bits       = 4096
default_md         = sha256
prompt             = no
distinguished_name = root_ca_dn
x509_extensions    = root_ca_extensions

[ root_ca_dn ]
C  = ${COUNTRY}
O  = ${ORGANIZATION}
OU = ${ORGANIZATIONAL_UNIT}
CN = ${ROOT_CA_COMMON_NAME}

[ root_ca_extensions ]
subjectKeyIdentifier   = hash
authorityKeyIdentifier = keyid:always,issuer
basicConstraints       = critical, CA:true, pathlen:1
keyUsage               = critical, keyCertSign, cRLSign
EOF

# ============================================================
# 生成无密码根 CA
# ============================================================

log "生成无密码根 CA 私钥"

openssl genrsa \
    -out "${ROOT_KEY}" \
    4096

chmod 400 "${ROOT_KEY}"

log "生成根 CA 证书"

openssl req \
    -config "${ROOT_CONFIG}" \
    -key "${ROOT_KEY}" \
    -new \
    -x509 \
    -sha256 \
    -days "${ROOT_CA_DAYS}" \
    -extensions root_ca_extensions \
    -out "${ROOT_CERT}"

chmod 444 "${ROOT_CERT}"

# ============================================================
# 中间 CA 配置
# ============================================================

log "生成中间 CA 配置"

cat > "${INTERMEDIATE_CONFIG}" <<EOF
[ req ]
default_bits       = 4096
default_md         = sha256
prompt             = no
distinguished_name = intermediate_ca_dn

[ intermediate_ca_dn ]
C  = ${COUNTRY}
O  = ${ORGANIZATION}
OU = ${ORGANIZATIONAL_UNIT}
CN = ${INTERMEDIATE_CA_COMMON_NAME}
EOF

cat > "${INTERMEDIATE_EXT}" <<'EOF'
[ intermediate_ca_extensions ]
subjectKeyIdentifier   = hash
authorityKeyIdentifier = keyid:always,issuer
basicConstraints       = critical, CA:true, pathlen:0
keyUsage               = critical, keyCertSign, cRLSign
EOF

# ============================================================
# 生成无密码中间 CA
# ============================================================

log "生成无密码中间 CA 私钥"

openssl genrsa \
    -out "${INTERMEDIATE_KEY}" \
    4096

chmod 400 "${INTERMEDIATE_KEY}"

log "生成中间 CA CSR"

openssl req \
    -config "${INTERMEDIATE_CONFIG}" \
    -new \
    -sha256 \
    -key "${INTERMEDIATE_KEY}" \
    -out "${INTERMEDIATE_CSR}"

log "使用根 CA 签发中间 CA"

openssl x509 \
    -req \
    -in "${INTERMEDIATE_CSR}" \
    -CA "${ROOT_CERT}" \
    -CAkey "${ROOT_KEY}" \
    -CAcreateserial \
    -days "${INTERMEDIATE_CA_DAYS}" \
    -sha256 \
    -extfile "${INTERMEDIATE_EXT}" \
    -extensions intermediate_ca_extensions \
    -out "${INTERMEDIATE_CERT}"

chmod 444 "${INTERMEDIATE_CERT}"

# ============================================================
# 构造 SAN
# ============================================================

log "构造 OpenBao 服务端证书 SAN"

declare -a DNS_NAMES=(
    "${SERVICE_NAME}"
    "${SERVICE_NAME}.${NAMESPACE}"
    "${SERVICE_NAME}.${NAMESPACE}.svc"
    "${SERVICE_NAME}.${NAMESPACE}.svc.${CLUSTER_DOMAIN}"

    "${ACTIVE_SERVICE_NAME}"
    "${ACTIVE_SERVICE_NAME}.${NAMESPACE}"
    "${ACTIVE_SERVICE_NAME}.${NAMESPACE}.svc"
    "${ACTIVE_SERVICE_NAME}.${NAMESPACE}.svc.${CLUSTER_DOMAIN}"

    "${STANDBY_SERVICE_NAME}"
    "${STANDBY_SERVICE_NAME}.${NAMESPACE}"
    "${STANDBY_SERVICE_NAME}.${NAMESPACE}.svc"
    "${STANDBY_SERVICE_NAME}.${NAMESPACE}.svc.${CLUSTER_DOMAIN}"

    "${INTERNAL_SERVICE_NAME}"
    "${INTERNAL_SERVICE_NAME}.${NAMESPACE}"
    "${INTERNAL_SERVICE_NAME}.${NAMESPACE}.svc"
    "${INTERNAL_SERVICE_NAME}.${NAMESPACE}.svc.${CLUSTER_DOMAIN}"

    "*.${INTERNAL_SERVICE_NAME}"
    "*.${INTERNAL_SERVICE_NAME}.${NAMESPACE}"
    "*.${INTERNAL_SERVICE_NAME}.${NAMESPACE}.svc"
    "*.${INTERNAL_SERVICE_NAME}.${NAMESPACE}.svc.${CLUSTER_DOMAIN}"
)

for ((i = 0; i < OPENBAO_REPLICAS; i++)); do
    DNS_NAMES+=(
        "${SERVICE_NAME}-${i}.${INTERNAL_SERVICE_NAME}"
        "${SERVICE_NAME}-${i}.${INTERNAL_SERVICE_NAME}.${NAMESPACE}"
        "${SERVICE_NAME}-${i}.${INTERNAL_SERVICE_NAME}.${NAMESPACE}.svc"
        "${SERVICE_NAME}-${i}.${INTERNAL_SERVICE_NAME}.${NAMESPACE}.svc.${CLUSTER_DOMAIN}"
    )
done

if [[ -n "${EXTRA_DNS_NAMES}" ]]; then
    read -r -a EXTRA_DNS_ARRAY <<< "${EXTRA_DNS_NAMES}"
    DNS_NAMES+=("${EXTRA_DNS_ARRAY[@]}")
fi

declare -a IP_ADDRESSES=(
    "127.0.0.1"
)

if [[ -n "${EXTRA_IP_ADDRESSES}" ]]; then
    read -r -a EXTRA_IP_ARRAY <<< "${EXTRA_IP_ADDRESSES}"
    IP_ADDRESSES+=("${EXTRA_IP_ARRAY[@]}")
fi

# ============================================================
# 服务端证书配置
# ============================================================

log "生成 OpenBao 服务端证书配置"

cat > "${SERVER_CONFIG}" <<EOF
[ req ]
default_bits       = 4096
default_md         = sha256
prompt             = no
distinguished_name = server_dn
req_extensions     = server_extensions

[ server_dn ]
C  = ${COUNTRY}
O  = ${ORGANIZATION}
OU = OpenBao
CN = ${SERVICE_NAME}.${NAMESPACE}.svc.${CLUSTER_DOMAIN}

[ server_extensions ]
basicConstraints = critical, CA:false
keyUsage         = critical, digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth, clientAuth
subjectAltName   = @alt_names

[ alt_names ]
EOF

dns_index=1

for dns_name in "${DNS_NAMES[@]}"; do
    printf 'DNS.%d = %s\n' \
        "${dns_index}" \
        "${dns_name}" \
        >> "${SERVER_CONFIG}"

    dns_index=$((dns_index + 1))
done

ip_index=1

for ip_address in "${IP_ADDRESSES[@]}"; do
    printf 'IP.%d = %s\n' \
        "${ip_index}" \
        "${ip_address}" \
        >> "${SERVER_CONFIG}"

    ip_index=$((ip_index + 1))
done

# ============================================================
# 生成无密码服务端证书
# ============================================================

log "生成无密码 OpenBao 服务端私钥"

openssl genrsa \
    -out "${SERVER_KEY}" \
    4096

chmod 400 "${SERVER_KEY}"

log "生成 OpenBao 服务端 CSR"

openssl req \
    -new \
    -sha256 \
    -key "${SERVER_KEY}" \
    -config "${SERVER_CONFIG}" \
    -out "${SERVER_CSR}"

log "使用中间 CA 签发 OpenBao 服务端证书"

openssl x509 \
    -req \
    -in "${SERVER_CSR}" \
    -CA "${INTERMEDIATE_CERT}" \
    -CAkey "${INTERMEDIATE_KEY}" \
    -CAcreateserial \
    -days "${SERVER_CERT_DAYS}" \
    -sha256 \
    -extfile "${SERVER_CONFIG}" \
    -extensions server_extensions \
    -out "${SERVER_CERT}"

chmod 444 "${SERVER_CERT}"

# ============================================================
# 生成证书链
# ============================================================

log "生成 CA 信任链"

cat \
    "${INTERMEDIATE_CERT}" \
    "${ROOT_CERT}" \
    > "${CA_CHAIN}"

log "生成服务端完整证书链"

cat \
    "${SERVER_CERT}" \
    "${INTERMEDIATE_CERT}" \
    > "${SERVER_FULLCHAIN}"

chmod 444 \
    "${CA_CHAIN}" \
    "${SERVER_FULLCHAIN}"

# ============================================================
# 验证证书
# ============================================================

log "验证根 CA 私钥"

openssl rsa \
    -in "${ROOT_KEY}" \
    -check \
    -noout

log "验证中间 CA 私钥"

openssl rsa \
    -in "${INTERMEDIATE_KEY}" \
    -check \
    -noout

log "验证服务端私钥"

openssl rsa \
    -in "${SERVER_KEY}" \
    -check \
    -noout

log "验证根 CA 证书"

openssl verify \
    -CAfile "${ROOT_CERT}" \
    "${ROOT_CERT}"

log "验证中间 CA 证书"

openssl verify \
    -CAfile "${ROOT_CERT}" \
    "${INTERMEDIATE_CERT}"

log "验证 OpenBao 服务端证书链"

openssl verify \
    -CAfile "${ROOT_CERT}" \
    -untrusted "${INTERMEDIATE_CERT}" \
    "${SERVER_CERT}"

# ============================================================
# 验证证书和私钥是否匹配
# ============================================================

log "验证服务端证书与私钥是否匹配"

CERT_PUBLIC_KEY_HASH="$(
    openssl x509 \
        -in "${SERVER_CERT}" \
        -pubkey \
        -noout |
    openssl sha256
)"

KEY_PUBLIC_KEY_HASH="$(
    openssl pkey \
        -in "${SERVER_KEY}" \
        -pubout |
    openssl sha256
)"

if [[ "${CERT_PUBLIC_KEY_HASH}" != "${KEY_PUBLIC_KEY_HASH}" ]]; then
    die "服务端证书与私钥不匹配"
fi

log "服务端证书与私钥匹配"

# ============================================================
# 自动创建 Kubernetes Secret
# ============================================================

if [[ "${CREATE_K8S_SECRET}" == "true" ]]; then
    log "创建或更新 Kubernetes Secret：${K8S_SECRET_NAME}"

    kubectl create namespace "${NAMESPACE}" \
        --dry-run=client \
        -o yaml |
    kubectl apply -f -

    kubectl -n "${NAMESPACE}" create secret generic "${K8S_SECRET_NAME}" \
        --from-file=tls.crt="${SERVER_FULLCHAIN}" \
        --from-file=tls.key="${SERVER_KEY}" \
        --from-file=ca.crt="${CA_CHAIN}" \
        --dry-run=client \
        -o yaml |
    kubectl apply -f -
fi

# ============================================================
# 输出结果
# ============================================================

log "证书生成完成"

cat <<EOF

输出目录：

  ${OUTPUT_DIR}

根 CA：

  私钥：
  ${ROOT_KEY}

  证书：
  ${ROOT_CERT}

中间 CA：

  私钥：
  ${INTERMEDIATE_KEY}

  证书：
  ${INTERMEDIATE_CERT}

OpenBao 服务端：

  私钥：
  ${SERVER_KEY}

  服务端证书：
  ${SERVER_CERT}

  服务端完整证书链：
  ${SERVER_FULLCHAIN}

  CA 信任链：
  ${CA_CHAIN}

查看服务端证书 SAN：

  openssl x509 \\
    -in '${SERVER_CERT}' \\
    -noout \\
    -ext subjectAltName

查看证书有效期：

  openssl x509 \\
    -in '${SERVER_CERT}' \\
    -noout \\
    -subject \\
    -issuer \\
    -dates

验证证书链：

  openssl verify \\
    -CAfile '${ROOT_CERT}' \\
    -untrusted '${INTERMEDIATE_CERT}' \\
    '${SERVER_CERT}'

EOF

if [[ "${CREATE_K8S_SECRET}" != "true" ]]; then
    cat <<EOF
创建 Kubernetes Secret：

  kubectl create namespace '${NAMESPACE}' \\
    --dry-run=client \\
    -o yaml | kubectl apply -f -

  kubectl -n '${NAMESPACE}' create secret generic '${K8S_SECRET_NAME}' \\
    --from-file=tls.crt='${SERVER_FULLCHAIN}' \\
    --from-file=tls.key='${SERVER_KEY}' \\
    --from-file=ca.crt='${CA_CHAIN}' \\
    --dry-run=client \\
    -o yaml | kubectl apply -f -

EOF
fi

warn "当前根 CA 和中间 CA 私钥均未设置密码。"
warn "请立即将 CA 私钥移出普通服务器，并使用离线加密介质保存。"
