# ShadowVault

Ein **Rootless iOS-Tweak** (`iphoneos-arm64`, Architekturen `arm64` + `arm64e`, **iOS 15–18**), mit dem du ausgewählte Apps hinter einem **zweiten Sperrbildschirm-Passwort** verstecken kannst.

## Funktionen

- **Zweitpasswort am Sperrbildschirm** (`SBFUserAuthenticationController`):
  - **Normal entsperren** (echter Code oder Face ID/Touch ID) → versteckte Apps bleiben unsichtbar.
  - **Geheimes Zweitpasswort eingeben** → wechselt in den **Geheim-Modus** und macht deine versteckten Apps sichtbar.
- **Zwei Modi für maximale Sicherheit**:
  1. **Auto-Unlock-Modus (direkt entsperren):** Hinterlege deinen echten Geräte-Code optional in SpringBoards **iOS-Keychain** (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`). Gibst du dein Zweitpasswort am Sperrbildschirm ein, entsperrt sich das iPhone direkt in den Geheim-Modus.
  2. **Scharfschalt-Modus (ohne Geräte-Code):** Wenn du deinen echten Code nicht speichern möchtest, sendet ShadowVault das Zweitpasswort niemals als Fehlversuch an den Secure Enclave (kein Sperr-Timer!). Ein leichtes Haptik-Feedback zeigt an, dass der Geheim-Modus scharfgeschaltet ist – dein nächstes echtes Entsperren (Code/Face ID) öffnet die versteckten Apps.
- **Sicherheit des Zweitpassworts:** Das Zweitpasswort wird **nie im Klartext** gespeichert, sondern ausschließlich als **gesalzener SHA-256-Hash** (mit Constant-Time-Vergleich).
- **Vollständige Versteck-Logik (konfigurierbar in den Einstellungen):**
  - Auf dem Home-Bildschirm & in der App-Mediathek ausblenden (`SBHIconModel`)
  - Im App-Switcher verstecken (`SBRecentAppLayouts`)
  - Direktstart über Spotlight / Siri / URL-Schemes blockieren (`SBUIController`)
  - Benachrichtigungen unterdrücken (`NCNotificationDispatcher`)
  - Beim Sperren automatisch wieder verstecken & laufende versteckte Apps beenden
- **Deutsches Einstellungsmenü (PreferenceBundle):**
  - Suchbarer **App-Picker** mit App-Icons (plus manuelles Hinzufügen von Bundle-IDs)
  - Live-Statusanzeige & Respring-Button
  - Rootless-sichere Speicherung unter `/var/jb/var/mobile/Library/Preferences/com.shadowvault.prefs.plist`

> **Technischer Hinweis zur iOS-Sicherheit (Secure Enclave):** iOS selbst akzeptiert auf Hardware-Ebene nur den echten Geräte-Code zur Entschlüsselung. Deshalb unterstützt ShadowVault sowohl Auto-Unlock über die iOS-Keychain von SpringBoard als auch den Scharfschalt-Modus ganz ohne Speicherung des echten Codes.

## Projektstruktur

```text
ShadowVault/
├── Makefile                                  # Theos Rootless Build (arm64 + arm64e, iOS 15+)
├── control                                   # Debian-Paketmetadaten (iphoneos-arm64)
├── ShadowVault.plist                         # SpringBoard-Filter
├── SVShared.h / SVShared.m                   # Hashing, Keychain-Übergabe & Rootless-Prefs
├── Tweak.x                                   # SpringBoard-Hooks
├── ShadowVaultPrefs/                         # Einstellungs-Bundle (iOS-Einstellungen)
│   ├── Makefile
│   ├── SVRootListController.h / .m
│   ├── SVAppPickerController.h / .m
│   └── Resources/
│       ├── Info.plist
│       └── Root.plist
├── layout/Library/PreferenceLoader/Preferences/
│   └── ShadowVaultPrefs.plist
└── .github/workflows/build.yml               # Automatischer .deb-Build via GitHub Actions
```

## `.deb` bauen mit GitHub Actions (empfohlen für Windows)

1. Erstelle ein neues (gerne privates) Repository auf GitHub.
2. Lade den gesamten Inhalt des Ordners `ShadowVault` hoch (`git init`, `git add .`, `git commit -m "Initial ShadowVault"`, `git push`).
3. Öffne im Repository den Tab **Actions** → der Workflow **Build ShadowVault (Rootless iOS 15-18)** startet automatisch (alternativ manuell über **Run workflow**).
4. Nach ca. 2–3 Minuten kannst du unter **Artifacts** die fertige Datei **`ShadowVault-rootless-iphoneos-arm64`** (enthält die `.deb`) herunterladen.
5. Installiere die `.deb`-Datei über **Sileo** oder **Zebra** auf deinem rootless-gejailbreakten iPhone (z. B. Dopamine oder palera1n rootless).

> Tipp: Wenn du einen Git-Tag wie `v1.0.0` pushst, hängt der Workflow die `.deb`-Datei automatisch an ein GitHub-Release an.

## Lokal bauen (macOS / Linux / WSL mit Theos)

```bash
export THEOS=~/theos
make clean
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless
```

Die fertige `.deb`-Datei liegt anschließend im Ordner `packages/`.

## Kompatibilität

- **iOS:** 15.0 – 18.x (Deployment Target 15.0)
- **Schema:** Rootless (`/var/jb`)
- **Architektur:** `iphoneos-arm64` (`arm64` + `arm64e`)
- **Abhängigkeiten:** `mobilesubstrate` (Substitute / ElleKit), `preferenceloader`, `firmware (>= 15.0)`
- Hinweis: Ob ein Jailbreak verfügbar ist, hängt vom jeweiligen Gerät und der iOS-Version ab (z. B. Dopamine auf iOS 15–16.x, palera1n rootless auf checkm8-Geräten auch neuer). Auf neueren iOS-Versionen schützt sich der Tweak durch Laufzeit-Checks (`objc_getClass` & `respondsToSelector:`) gegen Abstürze bei umbenannten privaten APIs.
