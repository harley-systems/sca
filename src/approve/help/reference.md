Approving requires access to the CA or sub-CA key. When using a YubiKey, this will prompt for the PIN.

If the entity's own key is on a security key (`use_security_key true`, as for a [user whose key is on a YubiKey](../procedures.md#client-certificate-on-a-yubikey)), `approve` also uploads the new certificate into the entity's slot, so that key must be attached. It then prints the PKCS#11 module and key URI, as [`security_key upload`](security_key.md#sca-security_key-upload) does.
