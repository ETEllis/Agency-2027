# Agency Signature

The first letter does both jobs. Use **A** for the icon and **Agency** for the wordmark. A normal text label keeps the same spelling for voice control, copy and paste, search and screen readers.

[Initial](Initial.svg) · [Ink wordmark](Agency-ink.svg) · [White wordmark](Agency-white.svg) · [Light icon](Icon-ink.svg) · [Dark icon](Icon-white.svg) · [Font](AgencySignature.ttf)

The font contains the custom capital and the five lowercase letters needed by the name. The 7.55-unit stroke follows the original two centerlines and keeps the same 812-unit advance in the font. The lowercase outlines originate in Instrument Sans at weight 670. The subset has its own name, spacing, baseline and stroke outline. Use regular weight with zero added tracking. Keep body text and filenames in the interface typeface. The font ships with its [SIL Open Font License](OFL.txt).

## Rebuild

Run from the repository root in a Python virtual environment. The generator reads the bundled Instrument Sans font and the two paths in Initial.svg.

```sh
python3 -m pip install -r brand/requirements.txt
python3 brand/build-signature.py
cp brand/AgencySignature.ttf brand/OFL.txt desktop/Agency/Sources/Agency/Backdrop/
cp brand/OFL.txt clients/android/app/src/main/assets/
desktop/Agency/Scripts/icons.sh
node scripts/studio-launch-assets.mjs
```

The Apple script needs librsvg. Android uses the two corresponding paths in an adaptive vector icon. Check both forms after any change to the initial. Regenerate the campaign title cards if the approved wordmark changes. No installation into the system font library is needed.
