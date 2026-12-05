# Test image for the YubiKey fixture broker: what a tests/hw/ script can use.
# Built by install.sh from tools/yubikey-touch/ (the build context).
# sca's signing path needs the pkcs11 engine (openssl -engine pkcs11) and p11tool
# (gnutls-bin); security_key init and unblock_pin need hexdump (bsdextrautils).
# tests/hw/piv_client_auth.sh also runs the docs' TLS client recipe through
# pkcs11-provider, with openssl s_client and curl.
FROM debian:stable-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      bash make openssh-client openssl opensc pcscd libccid python3 yubikey-manager yubico-piv-tool ykcs11 \
      gnupg scdaemon libengine-pkcs11-openssl gnutls-bin bsdextrautils git pkcs11-provider curl \
 && rm -rf /var/lib/apt/lists/*
COPY yubikey-fixture /usr/local/bin/yubikey-fixture
COPY broker/run-step /usr/local/bin/run-step
ENTRYPOINT ["/usr/local/bin/run-step"]
