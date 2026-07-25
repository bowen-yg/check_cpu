#!/usr/bin/env bash
#
# Detect CPU information on x86_64 Ubuntu / GitHub Actions runners.
#
# Output:
#   - CPU model/vendor/topology
#   - Compiler-detected microarchitecture
#   - Important CPU instruction-set extensions
#   - Highest supported x86-64 psABI level
#
# Usage:
#   chmod +x detect-cpu.sh
#   ./detect-cpu.sh
#
# Optional strict requirement:
#   ./detect-cpu.sh --require x86-64-v3
#
# Exit codes:
#   0: Detection succeeded, or required level is supported
#   1: Detection failed / unsupported platform
#   2: Required x86-64 level is not supported

set -euo pipefail

REQUIRED_LEVEL=""

usage() {
    cat <<'EOF'
Usage:
  detect-cpu.sh
  detect-cpu.sh --require x86-64-v2
  detect-cpu.sh --require x86-64-v3
  detect-cpu.sh --require x86-64-v4

Options:
  --require LEVEL   Fail with exit code 2 if LEVEL is not supported
  -h, --help        Show this help
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --require)
            if [[ $# -lt 2 ]]; then
                echo "Error: --require needs an argument" >&2
                exit 1
            fi
            REQUIRED_LEVEL="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Error: unknown argument: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

case "$REQUIRED_LEVEL" in
    ""|x86-64-v1|x86-64-v2|x86-64-v3|x86-64-v4)
        ;;
    *)
        echo "Error: invalid required level: $REQUIRED_LEVEL" >&2
        exit 1
        ;;
esac

command_exists() {
    command -v "$1" >/dev/null 2>&1
}

get_lscpu_value() {
    local key="$1"

    if command_exists lscpu; then
        LC_ALL=C lscpu 2>/dev/null |
            awk -F: -v key="$key" '
                $1 == key {
                    sub(/^[[:space:]]+/, "", $2)
                    print $2
                    exit
                }
            '
    fi
}

ARCH="$(uname -m)"

case "$ARCH" in
    x86_64|amd64)
        ;;
    *)
        echo "Unsupported architecture: $ARCH" >&2
        echo "This script only supports x86_64 Ubuntu runners." >&2
        exit 1
        ;;
esac

if [[ ! -r /proc/cpuinfo ]]; then
    echo "Error: /proc/cpuinfo is not readable" >&2
    exit 1
fi

CPU_FLAGS="$(
    awk -F: '
        /^flags[[:space:]]*:/ {
            value = $2
            sub(/^[[:space:]]+/, "", value)
            print value
            exit
        }
    ' /proc/cpuinfo
)"

if [[ -z "$CPU_FLAGS" ]]; then
    echo "Error: unable to read CPU flags from /proc/cpuinfo" >&2
    exit 1
fi

# Put spaces around the list to avoid partial matches.
CPU_FLAGS_PADDED=" $CPU_FLAGS "

has_flag() {
    local flag="$1"
    [[ "$CPU_FLAGS_PADDED" == *" $flag "* ]]
}

# Some Linux kernels expose the same feature with different names.
has_feature() {
    local feature="$1"

    case "$feature" in
        sse3)
            has_flag sse3 || has_flag pni
            ;;
        lahf_sahf)
            has_flag lahf_lm || has_flag lahf
            ;;
        lzcnt)
            has_flag lzcnt || has_flag abm
            ;;
        osxsave)
            # Linux normally exposes AVX only when the kernel/guest OS has
            # enabled the necessary XSAVE state. Some kernels omit the
            # literal "osxsave" flag from /proc/cpuinfo.
            has_flag osxsave ||
                { has_flag xsave && has_flag avx; }
            ;;
        syscall)
            has_flag syscall || has_flag syscall_sysret
            ;;
        *)
            has_flag "$feature"
            ;;
    esac
}

join_by() {
    local separator="$1"
    shift

    local first=1
    local item

    for item in "$@"; do
        if (( first )); then
            printf '%s' "$item"
            first=0
        else
            printf '%s%s' "$separator" "$item"
        fi
    done
}

check_level_features() {
    local -n required_features_ref="$1"
    local -n missing_features_ref="$2"

    missing_features_ref=()

    local feature
    for feature in "${required_features_ref[@]}"; do
        if ! has_feature "$feature"; then
            missing_features_ref+=("$feature")
        fi
    done

    (( ${#missing_features_ref[@]} == 0 ))
}

# x86-64 psABI microarchitecture levels.
V1_FEATURES=(
    lm
    cmov
    cx8
    fpu
    fxsr
    mmx
    syscall
    sse
    sse2
)

V2_FEATURES=(
    cx16
    lahf_sahf
    popcnt
    sse3
    ssse3
    sse4_1
    sse4_2
)

V3_FEATURES=(
    avx
    avx2
    bmi1
    bmi2
    f16c
    fma
    lzcnt
    movbe
    osxsave
)

V4_FEATURES=(
    avx512f
    avx512bw
    avx512cd
    avx512dq
    avx512vl
)

MISSING_V1=()
MISSING_V2_ONLY=()
MISSING_V3_ONLY=()
MISSING_V4_ONLY=()

check_level_features V1_FEATURES MISSING_V1 || true
check_level_features V2_FEATURES MISSING_V2_ONLY || true
check_level_features V3_FEATURES MISSING_V3_ONLY || true
check_level_features V4_FEATURES MISSING_V4_ONLY || true

SUPPORTS_V1=false
SUPPORTS_V2=false
SUPPORTS_V3=false
SUPPORTS_V4=false

if (( ${#MISSING_V1[@]} == 0 )); then
    SUPPORTS_V1=true
fi

if [[ "$SUPPORTS_V1" == true ]] &&
    (( ${#MISSING_V2_ONLY[@]} == 0 )); then
    SUPPORTS_V2=true
fi

if [[ "$SUPPORTS_V2" == true ]] &&
    (( ${#MISSING_V3_ONLY[@]} == 0 )); then
    SUPPORTS_V3=true
fi

if [[ "$SUPPORTS_V3" == true ]] &&
    (( ${#MISSING_V4_ONLY[@]} == 0 )); then
    SUPPORTS_V4=true
fi

if [[ "$SUPPORTS_V4" == true ]]; then
    MAX_LEVEL="x86-64-v4"
    MAX_LEVEL_NUMBER=4
elif [[ "$SUPPORTS_V3" == true ]]; then
    MAX_LEVEL="x86-64-v3"
    MAX_LEVEL_NUMBER=3
elif [[ "$SUPPORTS_V2" == true ]]; then
    MAX_LEVEL="x86-64-v2"
    MAX_LEVEL_NUMBER=2
elif [[ "$SUPPORTS_V1" == true ]]; then
    MAX_LEVEL="x86-64-v1"
    MAX_LEVEL_NUMBER=1
else
    MAX_LEVEL="unsupported-x86-64"
    MAX_LEVEL_NUMBER=0
fi

CPU_MODEL="$(get_lscpu_value "Model name")"
CPU_VENDOR="$(get_lscpu_value "Vendor ID")"
CPU_FAMILY="$(get_lscpu_value "CPU family")"
CPU_MODEL_NUMBER="$(get_lscpu_value "Model")"
CPU_STEPPING="$(get_lscpu_value "Stepping")"
CPU_COUNT="$(get_lscpu_value "CPU(s)")"
SOCKET_COUNT="$(get_lscpu_value "Socket(s)")"
CORE_PER_SOCKET="$(get_lscpu_value "Core(s) per socket")"
THREAD_PER_CORE="$(get_lscpu_value "Thread(s) per core")"
VIRTUALIZATION="$(get_lscpu_value "Virtualization")"
HYPERVISOR_VENDOR="$(get_lscpu_value "Hypervisor vendor")"
BYTE_ORDER="$(get_lscpu_value "Byte Order")"

if [[ -z "$CPU_MODEL" ]]; then
    CPU_MODEL="$(
        awk -F: '
            /^model name[[:space:]]*:/ {
                value = $2
                sub(/^[[:space:]]+/, "", value)
                print value
                exit
            }
        ' /proc/cpuinfo
    )"
fi

if [[ -z "$CPU_VENDOR" ]]; then
    CPU_VENDOR="$(
        awk -F: '
            /^vendor_id[[:space:]]*:/ {
                value = $2
                sub(/^[[:space:]]+/, "", value)
                print value
                exit
            }
        ' /proc/cpuinfo
    )"
fi

# GCC is usually the most useful way to translate CPUID information into a
# compiler microarchitecture name, such as cascadelake or znver3.
detect_gcc_microarchitecture() {
    local march=""

    if ! command_exists gcc; then
        return 1
    fi

    march="$(
        LC_ALL=C gcc -march=native -Q --help=target \
            -c -x c /dev/null -o /dev/null 2>/dev/null |
            awk '
                $1 == "-march=" {
                    print $2
                    exit
                }
            '
    )"

    if [[ -n "$march" && "$march" != "native" ]]; then
        printf '%s\n' "$march"
        return 0
    fi

    return 1
}

MICROARCH="$(detect_gcc_microarchitecture || true)"
MICROARCH_SOURCE="GCC -march=native"

if [[ -z "$MICROARCH" ]]; then
    MICROARCH="unknown-or-masked"
    MICROARCH_SOURCE="CPUID information unavailable to compiler"
fi

IMPORTANT_FEATURES=(
    aes
    pclmulqdq
    sha_ni
    popcnt
    sse3
    ssse3
    sse4_1
    sse4_2
    avx
    avx2
    f16c
    fma
    bmi1
    bmi2
    lzcnt
    movbe
    xsave
    osxsave
    avx512f
    avx512bw
    avx512cd
    avx512dq
    avx512vl
    avx_vnni
    avx512_vnni
    gfni
    vaes
    vpclmulqdq
    amx_tile
    amx_int8
    amx_bf16
)

SUPPORTED_IMPORTANT=()

for feature in "${IMPORTANT_FEATURES[@]}"; do
    if has_feature "$feature"; then
        SUPPORTED_IMPORTANT+=("$feature")
    fi
done

print_value() {
    local label="$1"
    local value="$2"

    if [[ -z "$value" ]]; then
        value="N/A"
    fi

    printf '  %-24s %s\n' "$label:" "$value"
}

print_level() {
    local level="$1"
    local supported="$2"
    shift 2
    local missing=("$@")

    if [[ "$supported" == true ]]; then
        printf '  %-12s supported\n' "$level:"
    else
        printf '  %-12s not supported' "$level:"

        if (( ${#missing[@]} > 0 )); then
            printf ' (missing: '
            join_by ", " "${missing[@]}"
            printf ')'
        fi

        printf '\n'
    fi
}

echo "============================================================"
echo " CPU / x86-64 Feature Detection"
echo "============================================================"

echo
echo "[System]"
print_value "Kernel architecture" "$ARCH"
print_value "Byte order" "$BYTE_ORDER"
print_value "Operating system" "$(
    if [[ -r /etc/os-release ]]; then
        . /etc/os-release
        printf '%s' "${PRETTY_NAME:-Linux}"
    else
        printf '%s' "Linux"
    fi
)"
print_value "Kernel" "$(uname -sr)"

echo
echo "[CPU]"
print_value "Model name" "$CPU_MODEL"
print_value "Vendor" "$CPU_VENDOR"
print_value "CPU family" "$CPU_FAMILY"
print_value "CPU model number" "$CPU_MODEL_NUMBER"
print_value "Stepping" "$CPU_STEPPING"
print_value "Logical CPUs" "$CPU_COUNT"
print_value "Sockets" "$SOCKET_COUNT"
print_value "Cores per socket" "$CORE_PER_SOCKET"
print_value "Threads per core" "$THREAD_PER_CORE"

echo
echo "[Microarchitecture]"
print_value "Compiler architecture" "$MICROARCH"
print_value "Detection source" "$MICROARCH_SOURCE"

echo
echo "[Virtualization]"
print_value "Virtualization support" "$VIRTUALIZATION"
print_value "Hypervisor vendor" "$HYPERVISOR_VENDOR"

if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
    echo
    echo "[GitHub Actions]"
    print_value "GitHub Actions" "$GITHUB_ACTIONS"
    print_value "Runner OS" "${RUNNER_OS:-N/A}"
    print_value "Runner architecture" "${RUNNER_ARCH:-N/A}"
    print_value "Runner name" "${RUNNER_NAME:-N/A}"
    print_value "Runner environment" "${RUNNER_ENVIRONMENT:-N/A}"
    print_value "Runner image OS" "${ImageOS:-N/A}"
    print_value "Runner image version" "${ImageVersion:-N/A}"
fi

echo
echo "[x86-64 psABI levels]"
print_level "x86-64-v1" "$SUPPORTS_V1" "${MISSING_V1[@]}"
print_level "x86-64-v2" "$SUPPORTS_V2" "${MISSING_V2_ONLY[@]}"
print_level "x86-64-v3" "$SUPPORTS_V3" "${MISSING_V3_ONLY[@]}"
print_level "x86-64-v4" "$SUPPORTS_V4" "${MISSING_V4_ONLY[@]}"

echo
print_value "Maximum level" "$MAX_LEVEL"

echo
echo "[Important instruction-set extensions]"
if (( ${#SUPPORTED_IMPORTANT[@]} > 0 )); then
    printf '  '
    join_by " " "${SUPPORTED_IMPORTANT[@]}"
    printf '\n'
else
    echo "  None detected"
fi

echo
echo "[Compiler recommendation]"
case "$MAX_LEVEL" in
    x86-64-v4)
        echo "  Portable level: -march=x86-64-v4"
        ;;
    x86-64-v3)
        echo "  Portable level: -march=x86-64-v3"
        ;;
    x86-64-v2)
        echo "  Portable level: -march=x86-64-v2"
        ;;
    x86-64-v1)
        echo "  Portable level: -march=x86-64"
        ;;
    *)
        echo "  No supported x86-64 compilation level detected."
        ;;
esac

if [[ "$MICROARCH" != "unknown-or-masked" ]]; then
    echo "  Runner-specific: -march=$MICROARCH"
    echo "  Native machine:  -march=native"
fi

if [[ -n "$HYPERVISOR_VENDOR" ]]; then
    echo
    echo "[Notice]"
    echo "  This runner is virtualized. The reported CPU model and flags are"
    echo "  the CPUID information exposed by the hypervisor, which can differ"
    echo "  from the physical host CPU."
fi

if [[ -n "$REQUIRED_LEVEL" ]]; then
    case "$REQUIRED_LEVEL" in
        x86-64-v1) REQUIRED_NUMBER=1 ;;
        x86-64-v2) REQUIRED_NUMBER=2 ;;
        x86-64-v3) REQUIRED_NUMBER=3 ;;
        x86-64-v4) REQUIRED_NUMBER=4 ;;
    esac

    echo
    echo "[Requirement]"

    if (( MAX_LEVEL_NUMBER >= REQUIRED_NUMBER )); then
        echo "  PASS: $REQUIRED_LEVEL is supported."
    else
        echo "  FAIL: $REQUIRED_LEVEL is required, but maximum is $MAX_LEVEL."
        exit 2
    fi
fi
