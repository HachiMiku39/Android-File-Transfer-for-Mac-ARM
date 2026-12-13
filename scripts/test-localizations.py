"""Validate every UI key/placeholder and real packaged Foundation language selection."""
import json,pathlib,plistlib,re,subprocess,sys
root=pathlib.Path(__file__).resolve().parent.parent
app=pathlib.Path(sys.argv[1]); executable=app/'Contents/MacOS/Android File Transfer ARM'
short_version=plistlib.loads((app/'Contents/Info.plist').read_bytes())['CFBundleShortVersionString']
catalogs={}
for lang in ('en','zh-Hans','zh-Hant','ja'):
    p=root/'Resources'/f'{lang}.lproj/Localizable.strings'
    catalogs[lang]=json.loads(subprocess.check_output(['plutil','-convert','json','-o','-',str(p)]))
base=catalogs['en']
for lang,values in catalogs.items():
    assert values.keys()==base.keys(),lang
    for key,value in values.items():
        assert re.findall(r'%(?:@|s|d)',key)==re.findall(r'%(?:@|s|d)',value),(lang,key)
for p in (root/'Sources/App').glob('*.swift'):
    for key in re.findall(r'\bL\(("(?:[^"\\]|\\.)*")',p.read_text()):
        assert json.loads(key) in base,(p,key)
for requested,expected in [('en','en'),('zh-CN','zh-Hans'),('zh-TW','zh-Hant'),('zh-HK','zh-Hant'),('ja','ja'),('fr','en')]:
    data=json.loads(subprocess.check_output([str(executable),'--localization-probe','-AppleLanguages',f'("{requested}")'],text=True))
    assert data['language']==expected,(requested,data)
    assert data['fileTransfer']==catalogs[expected]['File Transfer'],(requested,data)
    assert data['deviceControl']==catalogs[expected]['Device Control'],(requested,data)
    assert short_version in data['version'] and '%@' not in data['version'],data
data=json.loads(subprocess.check_output([str(executable),'--localization-probe','-AppleLanguages','("fr","ja")'],text=True))
assert data['language']=='ja',data
print(f'PASS: {len(base)} UI keys, 4 languages, regional variants and English fallback')
