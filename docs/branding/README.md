# SKY RDP / Skysoft identity

App name on the phone: **SKY RDP** (`DUO_APP_NAME` in `app/project.yml`). Bundle ID is unchanged.

Current icon: `app/DuoDesktop/Assets.xcassets/SkyeRDPAppIcon.appiconset/SkyeRDP-1024.png` (also used as `SkyRDPBrand` in the computer list). It is concept 12 of `icon/make-skyrdp-v3.py`: dark ink background, white "SKY" with the red Y, red "RDP".

- "SKY" is cut unchanged from the official Skysoft wordmark, https://www.skysoft.com.tr/assets/img/logo-full.png (copy in `icon/skysoft-logo-full.png`). It is enlarged by resampling and re-thresholding its masks; its shapes are not redrawn.
- "RDP" is built from the wordmark's own measurements: capitals 120 tall, stroke 20, bars at 0/50/100, 11 between letters. D is a stem plus the O's right half, P a stem plus an S-sized loop, R the P plus a leg like the K's arm.
- Palette from the official site CSS: red #ff202b, ink #0b0e14, white.

To rebuild: `python icon/make-skyrdp-v3.py icon/skysoft-logo-full.png <out_dir>` (Pillow, NumPy, and Bahnschrift only for preview labels).
