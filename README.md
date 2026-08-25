# OpenSC support for Nexus-profiled IDPrime MD940 tokens

This project adds native Linux support for an IDPrime MD940 token profile used
with Nexus Personal middleware and Halcom-issued electronic certificates. It is
a focused patch for OpenSC, together with reproducible build, registration, and
verification scripts.

The patch is intentionally limited to the exact card ATR listed below. It does
not replace the system OpenSC package and does not modify the USB reader driver.

> [!IMPORTANT]
> This is an independent compatibility project, not an official release from
> OpenSC, Halcom, Thales, or Nexus. Test it with your token before relying on it
> for production use.

## Supported profile

| Property | Value |
| --- | --- |
| Reader USB ID | `08e6:3438` |
| Reader name | `Gemalto USB Shell Token V2` |
| Card platform | IDPrime MD940 |
| Card ATR | `3B:7F:96:00:00:80:31:80:65:B0:85:59:56:FB:12:02:C1:82:90:00` |
| PKCS#11 token label | `Electronic ID` |
| PKCS#15 manufacturer | `Technology Nexus AB` |
| OpenSC base | 0.27.1 development tree, commit `ea7acf886ccd37e3b9c565c66c0a18ab1e69bb19` |

Other cards, including other MD940 profiles, are not claimed by this driver
unless their ATR is added and tested explicitly.

## The problem

The USB and CCID layers already work on Linux. The failure occurs one layer
above the reader:

| Layer | Linux component | Status without this patch |
| --- | --- | --- |
| USB reader | kernel USB support and `libccid` | Supported |
| Smart-card transport | `pcscd` / PC/SC | Supported |
| Card application | OpenSC card driver | Unsupported profile |
| Browser interface | PKCS#11 through NSS | No certificate until OpenSC recognizes the card |

Stock OpenSC knows the standard Thales/Gemalto IDPrime application and file
layout. This token instead exposes a Nexus PKCS#15 application at:

```text
A00000004149444E5850154E47
```

Before that application is selected, the normal master-file selection used
during card discovery is rejected. OpenSC therefore cannot reach the PKCS#15
objects and reports the card as unsupported.

After selecting the Nexus application, the token exposes a conventional
PKCS#15 tree under `3F00/5015`. Certificate enumeration and PIN verification
can then use OpenSC's existing ISO 7816 and PKCS#15 implementation. Private-key
signing requires an additional card-specific sequence:

1. Select the signing key and the SHA-2 RSA algorithm with Manage Security
   Environment.
2. Load the already-computed digest with `PSO 2A 90 A0`.
3. Retrieve the RSA signature with `PSO 2A 9E 9A`.

The patch implements that missing card-driver layer. The private key never
leaves the token.

## Repository contents

- `patches/opensc-nexus-idprime.patch` — OpenSC driver and build integration.
- `build-local.sh` — fetches the pinned OpenSC revision, applies the patch,
  builds it, and installs it under `dist/opensc`.
- `register-user.sh` — registers the resulting PKCS#11 module for p11-kit and
  the Chromium NSS Shared DB while preventing duplicate stock/patched OpenSC
  registrations.
- `verify-native.sh` — performs non-secret discovery checks and an optional
  on-card signature test.

The OpenSC changes add `src/libopensc/card-nexus.c`, register the driver before
the broader IAS/IDPrime matches, and include it in the Automake and Windows
build lists.

## Requirements

The commands below target Debian, Ubuntu, and Linux Mint. Equivalent packages
can be used on other distributions.

```bash
sudo apt update
sudo apt install build-essential autoconf automake libtool pkg-config git \
  libpcsclite-dev libssl-dev pcscd libccid pcsc-tools libnss3-tools
sudo systemctl enable --now pcscd.socket
```

Confirm that PC/SC sees a reader and an inserted card:

```bash
pcsc_scan
```

Stop `pcsc_scan` with Ctrl+C before continuing.

## Build

From a clone of this repository:

```bash
./build-local.sh
```

The script fetches the pinned OpenSC source revision, applies the public patch,
and installs the local build here:

```text
dist/opensc/
└── lib/
    └── opensc-pkcs11.so
```

No files under `/usr` are replaced. Set `BUILD_JOBS` to change the default
parallel build count, or `OPENSC_INSTALL_PREFIX` to select another local
installation prefix.

## Verify the card

The discovery test does not ask for a PIN:

```bash
./verify-native.sh
```

Expected result:

```text
PASS: reader, Nexus driver, PKCS#15 objects, PKCS#11 token, and certificate
```

For a complete signing test:

```bash
./verify-native.sh --sign
```

Enter PIN1 only in the interactive PKCS#11 prompt. The script never accepts a
PIN argument, never echoes it, and deletes its temporary signature and public
certificate when it exits.

## Chrome, Chromium, and Brave

On Linux, Chromium-based browsers use an NSS Shared DB for client certificates
and PKCS#11 modules. Chromium M146 and newer default to
`$HOME/.local/share/pki/nssdb` (or `$XDG_DATA_HOME/pki/nssdb`), but continue
using `$HOME/.pki/nssdb` when that older database already exists. See
[Chromium's Linux certificate documentation](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/docs/linux/cert_management.md).

1. Start the browser once so that it creates its NSS database.
2. Fully quit every Chrome, Chromium, and Brave process.
3. Register the module:

   ```bash
   ./register-user.sh
   ```

4. Reopen the browser and visit the service that requests the client
   certificate.
5. Select the certificate shown under the `Electronic ID` token and enter
   PIN1 when prompted.

For conventional, non-sandboxed Linux packages running under the same user,
one NSS registration is normally sufficient for Chrome, Chromium, and Brave.
The script detects the current Chromium NSS location, preserves the original
`pkcs11.txt` once, and refuses to modify the database while one of those
browsers is running. It also installs a per-user p11-kit override and removes
other direct OpenSC entries from the Chromium NSS database. This ensures that
the stock and patched OpenSC libraries do not both operate the same card. The
local build is a complete OpenSC build; it is not only the Nexus card driver.

You can confirm registration with:

```bash
NSS_DB=${HOME}/.pki/nssdb
test -d "$NSS_DB" || NSS_DB="${XDG_DATA_HOME:-$HOME/.local/share}/pki/nssdb"
modutil -dbdir "sql:$NSS_DB" -list "OpenSC Nexus IDPrime"
```

Snap and Flatpak browsers may not be able to load a library outside their
sandbox. Use a native distribution package or explicitly make the module path
available inside the sandbox.

## Firefox

Firefox maintains its own PKCS#11 module registry per profile. Registering the
module in Chromium's NSS Shared DB therefore does not make it appear in
Firefox.

To load it for one Firefox profile:

1. Build the module with `./build-local.sh`.
2. In Firefox, open **Settings → Privacy & Security → Certificates → Security
   Devices**.
3. Select **Load**.
4. Use `OpenSC Nexus IDPrime` as the module name.
5. Use the absolute path printed by this command as the module filename:

   ```bash
   realpath dist/opensc/lib/opensc-pkcs11.so
   ```

6. Confirm that `Electronic ID` appears in the device list, close the dialog,
   and retry the client-certificate website.

Mozilla documents PKCS#11 modules as sources of browser keys and certificates
in the [Firefox PKCS#11 API documentation](https://developer.mozilla.org/en-US/docs/Mozilla/Add-ons/WebExtensions/API/pkcs11).
Administrators can deploy the same library with Firefox's
[SecurityDevices enterprise policy](https://mozilla.github.io/policy-templates/#securitydevices).

If command-line registration is preferred, find the active profile's **Root
Directory** in `about:profiles`, fully quit Firefox, and run:

```bash
modutil -dbdir "sql:/absolute/path/to/firefox/profile" \
  -add "OpenSC Nexus IDPrime" \
  -libfile "/absolute/path/to/dist/opensc/lib/opensc-pkcs11.so" \
  -force
```

Do not register the same module twice in one Firefox profile.

The card's selected application and authenticated state are shared below the
browser level. A different process that loads a second, stock OpenSC module can
therefore disturb a Firefox login even though Firefox itself has only the
patched module registered. Run `./register-user.sh`, fully restart applications
that use Chromium internally, and keep only the patched OpenSC module active
for this reader.

## Troubleshooting

### No reader in `pcsc_scan`

This is below OpenSC. Check that `pcscd` is running, `libccid` is installed,
and the USB device is visible with `lsusb`.

### `Unsupported card`

Run the locally built tool, not the distribution's stock OpenSC:

```bash
dist/opensc/bin/opensc-tool --name
```

If the ATR differs from the supported value above, do not broaden the match
without confirming the application and signing protocol on that card.

### Command-line verification passes but a browser shows no certificate

Check that the browser has loaded
`dist/opensc/lib/opensc-pkcs11.so`, then fully restart it. Chromium-based
browsers need the NSS registration described above; Firefox needs separate
per-profile registration.

### PIN is accepted but the TLS handshake stalls or times out

Check for two OpenSC builds managing the same reader:

```bash
p11-kit list-modules

NSS_DB=${HOME}/.pki/nssdb
test -d "$NSS_DB" || NSS_DB="${XDG_DATA_HOME:-$HOME/.local/share}/pki/nssdb"
modutil -dbdir "sql:$NSS_DB" -list
```

There should be only one OpenSC module for this card, and its library must be
the locally built `dist/opensc/lib/opensc-pkcs11.so`. Fully quit Firefox,
Chrome/Chromium/Brave, and applications with embedded Chromium before changing
module registration, then run `./register-user.sh` and reopen them.

### Login pauses before asking for the PIN, then succeeds

This is different from a signing failure. Normal browser tabs share their
network connections and TLS session state, so opening a new tab after logout
does not necessarily start a fresh client-authentication handshake immediately.
If the PIN prompt eventually appears and login succeeds, the PKCS#11 signing
path is working. Wait for the prompt, or use a private window or a full browser
restart when a fresh network context is required. A driver failure occurs after
the PIN prompt and normally ends with a TLS signature error or timeout.

### PIN failures

Stop after an unexpected PIN failure. Repeated incorrect attempts can block the
card. This project does not reset, unblock, store, or recover PINs.

## Removal

This project does not replace the distribution OpenSC package. To unregister
the module, close the affected applications, remove
`~/.config/pkcs11/modules/opensc-pkcs11.module`, and delete
`OpenSC Nexus IDPrime` from the relevant NSS database with `modutil`.

Removing the per-user p11-kit file exposes the distribution's system OpenSC
definition again. The registration script preserves the previous files as
`opensc-pkcs11.module.before-opensc-nexus` and
`pkcs11.txt.before-opensc-nexus`; use those backups as a reference if other
custom PKCS#11 registrations must be restored.

The generated `.build` and `dist` directories can then be removed without
affecting the system OpenSC installation.

## Development status

The patch is based on the OpenSC master revision shown in the support table.
It is related to [OpenSC issue #3550](https://github.com/OpenSC/OpenSC/issues/3550).
When rebasing onto a newer OpenSC revision, run `git apply --check`, build the
full library, and repeat both discovery and on-card signing tests.

Bug reports should include the OpenSC revision, ATR, reader model, and sanitized
debug output. Never publish a PIN, private key, unredacted certificate,
USB capture, or browser network log.

## License

The OpenSC patch and driver are distributed under the GNU Lesser General Public
License, version 2.1 or later. See [LICENSE](LICENSE).
