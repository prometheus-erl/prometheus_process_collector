#!/bin/sh
# Installs OTP and rebar3 in the FreeBSD CI VM, then builds the NIF and runs
# eunit. The package name and install path vary, so find an erl that is
# exactly OTP_MAJOR: a package reshuffle then fails here instead of testing
# another OTP.
set -eu

: "${OTP_MAJOR:?OTP_MAJOR must be set}"
: "${REBAR3_VSN:?REBAR3_VSN must be set}"
SHIM="${PWD}/.ci-bin"

# ca_root_nss: rebar3 reads the OS trust store, and 14.x has no bundle in base
# at any path public_key checks.
sudo pkg install -y curl ca_root_nss "erlang-runtime${OTP_MAJOR}" </dev/null ||
    sudo pkg install -y curl ca_root_nss erlang </dev/null

candidates() {
    ls /usr/local/lib/erlang*/bin/erl 2>/dev/null || true
    command -v erl 2>/dev/null || true
}

ERL=""
for candidate in $(candidates); do
    release=$("${candidate}" -noshell \
        -eval 'io:format("~s",[erlang:system_info(otp_release)]),halt().' 2>/dev/null || echo 0)
    case "${release}" in
        '' | *[!0-9]*) continue ;;
    esac
    if [ "${release}" -eq "${OTP_MAJOR}" ]; then
        ERL="${candidate}"
        break
    fi
done

if [ -z "${ERL}" ]; then
    echo "no OTP ${OTP_MAJOR} found among:" >&2
    candidates >&2
    exit 1
fi
echo "using ${ERL}"

mkdir -p "${SHIM}"
curl -fsSLo "${SHIM}/rebar3" \
    "https://github.com/erlang/rebar3/releases/download/${REBAR3_VSN}/rebar3"
chmod +x "${SHIM}/rebar3"
BINDIR=$(dirname "${ERL}")
export PATH="${SHIM}:${BINDIR}:${PATH}"

rebar3 compile
rebar3 eunit
