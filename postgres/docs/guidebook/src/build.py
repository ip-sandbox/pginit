#!/usr/bin/env python3
"""案内冊子を組み立てる。使い方: python3 build.py 書体のディレクトリ

book.html（本文）、style.css（見た目）、art.svg（イラストの部品）から、次の2つを作る。
  ../index.html      書体を埋め込んだ、1ファイルで読めるHTML
  ../guidebook.pdf   A4のPDF（--pdf を付けたとき。NodeとPlaywrightが必要）

書体はすべて SIL Open Font License 1.1。漢字が日本の字形になるよう、日本語用に作られた書体だけを使う。
  本文    英数字は Nunito、日本語は Zen Maru Gothic
  コード  英数字は JetBrains Mono、日本語は M PLUS 1 Code
書体にない文字があると、環境によって別の国の字形で代用されるので、その場合は作成を止める。TTFは次で取得できる。
  npm i @expo-google-fonts/zen-maru-gothic @expo-google-fonts/nunito \
        @expo-google-fonts/m-plus-1-code @expo-google-fonts/jetbrains-mono
Pythonには fonttools と brotli が必要。
"""
import base64, io, pathlib, re, subprocess, sys
from fontTools import subset
from fontTools.ttLib import TTFont

here = pathlib.Path(__file__).resolve().parent
out = here.parent
fonts = pathlib.Path(sys.argv[1])
body = (here / "book.html").read_text()

def talk(m):
    who, face, text = m[1], m[2] or "smile", m[3]
    name = {"zou": "ゾウ先輩", "pos": "ポスくん"}[who]
    box = {"zou": "0 0 200 210", "pos": "0 0 160 210"}[who]
    return (f'<div class="talk {who}"><svg viewBox="{box}" role="img" aria-label="{name}"><use href="#{who}"/>'
            f'<use href="#{who}-{face}"/></svg><div class="say"><b>{name}</b><p>{text}</p></div></div>')

def opener(m):
    no, title, sub, art = m[1], m[2], m[3], m[4]
    return (f'<header class="opener" id="ch{no}"><div class="no"><span>{no}</span>章</div>'
            f'<div><h2>{title}</h2><p>{sub}</p></div></header><figure class="scene">{art}</figure>')

body = re.sub(r'<(zou|pos)(?: face="(\w+)")?>(.*?)</\1>', talk, body, flags=re.S)
body = re.sub(r'<opener no="(\d+)" title="(.*?)" sub="(.*?)">(.*?)</opener>', opener, body, flags=re.S)
body = re.sub(r'<matome>(.*?)</matome>', r'<aside class="matome"><h4>この章のまとめ</h4><ul>\1</ul></aside>', body, flags=re.S)

# ページ番号。表紙は数えるが表示しない
pages, where, chapter = [], {}, ""
for i, m in enumerate(re.finditer(r'<page(?: class="([\w ]*)")?(?: foot="(.*?)")?>(.*?)</page>', body, re.S), 1):
    cls, chapter, html = m[1] or "", m[2] or chapter, m[3]
    for x in re.findall(r'id="([\w-]+)"', html):
        where.setdefault(x, i)
    foot = "" if "cover" in cls else f'<footer><span>{chapter}</span><b>{i}</b></footer>'
    pages.append(f'<section class="page {cls}">{html}{foot}</section>')
html = re.sub(r'\{\{p:([\w-]+)\}\}', lambda m: str(where[m[1]]), "\n".join(pages))

css = (here / "style.css").read_text()
art = (here / "art.svg").read_text()
title = "テーブルを作った、そのあとの話"

def face(family, weight, path, chars):
    f = TTFont(path)
    o = subset.Options(); o.flavor = "woff2"; o.layout_features = ["*"]
    s = subset.Subsetter(o); s.populate(text=chars); s.subset(f)
    f.flavor = "woff2"; b = io.BytesIO(); f.save(b)
    data = base64.b64encode(b.getvalue()).decode()
    return f'@font-face{{font-family:"{family}";font-weight:{weight};src:url(data:font/woff2;base64,{data}) format("woff2")}}\n'

chars = "".join(sorted(set(html + title + art)))
ascii_chars = "".join(map(chr, range(0x20, 0x7f)))
z, c = "ZenMaruGothic_", "MPLUS1Code_"
find = lambda n: next(fonts.rglob(n + ".ttf"))
missing = set(chars) - set(map(chr, TTFont(find(z + "500Medium")).getBestCmap())) - set("\n\t")
if missing: sys.exit("書体にない文字: " + "".join(sorted(missing)))
ff = ("".join(face("Nunito", w, find(f"Nunito_{w}{n}"), ascii_chars) for w, n in ((600, "SemiBold"), (700, "Bold"), (900, "Black")))
      + face("JetBrains Mono", 500, find("JetBrainsMono_500Medium"), ascii_chars) + face("Zen Maru Gothic", 500, find(z + "500Medium"), chars) + face("Zen Maru Gothic", 700, find(z + "700Bold"), chars)
      + face("Zen Maru Gothic", 900, find(z + "900Black"), chars) + face("M PLUS 1 Code", 500, find(c + "500Medium"), chars))
(out / "index.html").write_text(f'''<!DOCTYPE html>
<html lang="ja"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>{title}</title>
<!-- src/build.py で作ったファイル。直すときは src/ の中を直して作り直す。埋め込んだ書体は SIL Open Font License 1.1 -->
<style>{ff}{css}</style></head>
<body>{art}<main>{html}</main></body></html>
''')
print(len(pages), "ページ")
if "--pdf" in sys.argv:
    js = '''const {chromium}=require("playwright");(async()=>{const b=await chromium.launch();const p=await b.newPage({viewport:{width:1000,height:1200}});
await p.goto("file://"+process.argv[1]);await p.evaluate(()=>document.fonts.ready);await p.emulateMedia({media:"print"});
const over=await p.evaluate(()=>[...document.querySelectorAll(".page")].map((e,i)=>{const f=e.querySelector("footer");if(!f)return null;const lim=f.getBoundingClientRect().top;let m=0;
for(const c of e.children)if(c!==f)m=Math.max(m,c.getBoundingClientRect().bottom);const w=[...e.querySelectorAll("*")].some(x=>x.scrollWidth>x.clientWidth+2&&getComputedStyle(x).display==="block");return [i+1,Math.round(lim-m),w]}).filter(Boolean));
console.log("余白(px):",over.map(x=>x[0]+":"+x[1]+(x[2]?"横!":"")).join(" "));
await p.pdf({path:process.argv[2],preferCSSPageSize:true,printBackground:true,outline:true,tagged:true});await b.close()})()'''
    subprocess.run(["node", "-e", js, str(out / "index.html"), str(out / "guidebook.pdf")], check=True)
