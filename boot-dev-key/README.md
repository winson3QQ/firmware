# The #405 boot DEVELOPMENT key — PUBLIC, anyone can sign with it

**This private key is published on purpose. It is not a secret and not a basis of trust.** (Batman #405,
design `docs/design/405-signed-boot-design-v3.md` §2.5, decision 1c.)

- `scripts/sign-boot-img.sh` signs every CI `boot.img` with it, so the format and the signing step are exercised from
  day one. Nothing trusts it: no node's OTP or EEPROM carries its hash (v2.0 is level 2, no verification).
- `dev-boot-key.fpr` = sha256 of the public key (DER SubjectPublicKeyInfo), the value an OTP / EEPROM provisioning
  step would burn. Batman's `scripts/dev-boot-key.fpr` is the DENY list: #115's provisioning tool refuses to burn it,
  and `release-sign.sh` refuses a `rel` under it once a production key exists. CI checks this file, the key, and
  Batman's list agree.
- Never put this key's hash into a production device. A production boot key is a different key (#115, v2.3).
