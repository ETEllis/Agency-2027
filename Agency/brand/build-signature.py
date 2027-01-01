#!/usr/bin/env python3
"""Create the Agency wordmark and logo font using the studio's original A.
Run from any directory with the packages in brand/requirements.txt.
Only six characters are intended for typesetting, specifically the name Agency.
"""
from pathlib import Path
import shutil
from xml.etree import ElementTree as ET

import pathops
from fontTools.ttLib import TTFont
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.svgLib.path import parse_path
from fontTools.varLib.instancer import instantiateVariableFont

folder = Path(__file__).resolve().parent
root = folder.parent
web = root / 'internal/studio/web'
out = folder / 'AgencySignature.ttf'
word = 'Agency'
paper, ink = '#ffffff', '#101114'
a = pathops.Path()
paths = ET.parse(folder / 'Initial.svg').getroot()
for path in paths:
    parse_path(path.attrib['d'], a.getPen())
a.stroke(float(paths.attrib['stroke-width']), pathops.LineCap.ROUND_CAP, pathops.LineJoin.ROUND_JOIN, 4)
a.convertConicsToQuads(0.004)
a.simplify(clockwise=True)
x0,y0,x1,y1 = a.bounds
scale = 735 / (y1 - y0)
a = a.transform(scale,0,0,-scale,15-x0*scale,y1*scale-8)
a.simplify(clockwise=True)
pen = TTGlyphPen(None)
a.draw(Cu2QuPen(pen, max_err=.45))
base = TTFont(web / 'instrument-sans-latin-wght-normal.woff2')
ref = instantiateVariableFont(base, {'wght': 670})
assert ref['head'].unitsPerEm == 1000
order = ['.notdef', *word]
glyphs = {'.notdef': TTGlyphPen(None).glyph(), 'A': pen.glyph()}
metrics = {'.notdef':(500,0), 'A':(812,15)}
for ch, tracking in zip(word[1:], [-34, -28, -29, -22, 0]):
    name = ref.getBestCmap()[ord(ch)]
    path = TTGlyphPen(None)
    ref.getGlyphSet()[name].draw(path)
    glyphs[ch] = path.glyph()
    advance, left = ref['hmtx'][name]
    metrics[ch] = (advance+tracking, left)
family = FontBuilder(1000, isTTF=True)
family.setupGlyphOrder(order)
family.setupCharacterMap({ord(c):c for c in word})
family.setupGlyf(glyphs)
family.setupHorizontalMetrics(metrics)
family.setupHorizontalHeader(ascent=970, descent=-250)
family.setupNameTable({
    'familyName':'Agency Signature', 'styleName':'Regular',
    'uniqueFontIdentifier':'Agency Signature 1.1',
    'fullName':'Agency Signature Regular', 'psName':'AgencySignature-Regular',
    'version':'Version 1.100',
    'copyright':'Copyright 2022 The Instrument Sans Project Authors. Copyright 2027 Agency contributors. Custom capital A, spacing and subset.',
    'licenseDescription':'Licensed under the SIL Open Font License, Version 1.1.',
    'licenseInfoURL':'https://openfontlicense.org/'
})
family.setupOS2(sTypoAscender=970, sTypoDescender=-250, usWinAscent=970,
                usWinDescent=250, sxHeight=510, sCapHeight=720, fsType=0, usWeightClass=400)
family.setupPost()
family.setupMaxp()
# Fixed build metadata keeps image and font digests stable across machines.
family.font.recalcTimestamp=False
family.font["head"].fontRevision=1.1
family.font['head'].created=family.font['head'].modified=3881606400
family.save(out)
font=TTFont(out, recalcTimestamp=False)
assert ''.join(map(chr,sorted(font.getBestCmap())))==''.join(sorted(word))
font.flavor='woff2'
font.save(web/'agency-signature.woff2')
gset=font.getGlyphSet()
advance=0
paths=[]
for name in word:
    pen=SVGPathPen(gset)
    gset[name].draw(TransformPen(pen,(1,0,0,-1,advance,740)))
    paths.append(pen.getCommands())
    advance += font['hmtx'][name][0]
for appearance,paint,stock in [('ink',ink,paper),('white',paper,ink)]:
    svg=(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {advance+4} 968" '
         f'width="{advance+4}" height="968" role="img" aria-label="Agency">'
         f'<path fill="{paint}" d="{"".join(paths)}"/></svg>\n')
    (folder/f'Agency-{appearance}.svg').write_text(svg)
    icon=('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1200 1200" '
          'width="1024" height="1024" role="img" aria-label="Agency">'
          f'<rect width="1200" height="1200" fill="{stock}"/>'
          f'<path fill="{paint}" transform="translate(182 220)" d="{paths[0]}"/></svg>\n')
    (folder/f'Icon-{appearance}.svg').write_text(icon)
shutil.copyfile(folder/'Icon-white.svg',web/'mark.svg')
shutil.copyfile(folder/'Icon-white.svg',root/'desktop/Agency/Artwork/Mark.svg')
android=root/'clients/android/app/src/main/res/font'
android.mkdir(exist_ok=True)
shutil.copyfile(out,android/'agency_signature.ttf')
license_text=(web/'instrument-sans-OFL.txt').read_text()
license_text=license_text.replace('\n','\nCopyright 2027 Agency contributors (custom initial, spacing and wordmark subset)\n',1)
(folder/'OFL.txt').write_text(license_text)
(web/'agency-signature-OFL.txt').write_text(license_text)
print('Agency Signature',advance, 'units,',out.stat().st_size,'bytes')
