import re, sys, zipfile, shutil
F = 'Apple SD Gothic Neo'
src = sys.argv[1]; tmp = src + '.tmp'
with zipfile.ZipFile(src) as zin, zipfile.ZipFile(tmp, 'w', zipfile.ZIP_DEFLATED) as zout:
    for item in zin.infolist():
        data = zin.read(item.filename)
        name = item.filename
        if name.startswith('ppt/theme/') and name.endswith('.xml'):
            x = data.decode('utf-8')
            x = re.sub(r'<a:ea typeface="[^"]*"\s*/>', f'<a:ea typeface="{F}"/>', x)
            x = re.sub(r'<a:font script="Hang" typeface="[^"]*"\s*/>', f'<a:font script="Hang" typeface="{F}"/>', x)
            data = x.encode('utf-8')
        if (name.startswith('ppt/slides/slide') or name.startswith('ppt/slideLayouts/') or name.startswith('ppt/slideMasters/')) and name.endswith('.xml'):
            x = data.decode('utf-8')
            # every run: Hangul in the same face as Latin (the deck's own theme font)
            x = re.sub(r'(<a:rPr\b[^>]*>)(.*?)(</a:rPr>)',
                       lambda m: m.group(0) if '<a:ea ' in m.group(2) else m.group(1) + m.group(2) + f'<a:latin typeface="{F}"/><a:ea typeface="{F}"/>' + m.group(3),
                       x, flags=re.S)
            x = x.replace('lang="en-US"', 'lang="ko-KR"')
            data = x.encode('utf-8')
        zout.writestr(item, data)
shutil.move(tmp, src)
