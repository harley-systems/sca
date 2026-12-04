# Test image for the YubiKey fixture broker: what a tests/hw/ script can use.
# Built by install.sh from tools/yubikey-touch/ (the build context).
# sca's signing path needs the pkcs11 engine (openssl -engine pkcs11) and p11tool
# (gnutls-bin); security_key init and unblock_pin need hexdump (bsdextrautils).
FROM debian:stable-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      bash make openssh-client openssl opensc pcscd libccid python3 yubikey-manager yubico-piv-tool ykcs11 \
      libengine-pkcs11-openssl gnutls-bin bsdextrautils gnupg scdaemon git \
 && rm -rf /var/lib/apt/lists/*
COPY yubikey-fixture /usr/local/bin/yubikey-fixture
COPY broker/run-step /usr/local/bin/run-step
ENTRYPOINT ["/usr/local/bin/run-step"]
