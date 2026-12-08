"""يضيف إلى assets/data/quran.db جدول lines: تقسيم كل صفحة إلى أسطر مصحف المدينة (15 سطراً)
كما في طبعة مجمع الملك فهد 1441 (QPC V2)، ليعرض التطبيق الصفحة سطراً بسطر كالمصحف المطبوع.

المصدر: github.com/zonetecde/mushaf-layout (فرع v2، مجلد mushaf/QPC2، مأخوذ من Quran.com)،
ومنه نأخذ أين يبدأ كل سطر وأين ينتهي فقط؛ النص نفسه يبقى نص المجمع (الإصدار 18) كما هو.

الاستعمال: python3 tools/add_layout.py hafsData_v18.json mushaf-layout/mushaf/QPC2 assets/data/quran.db

كل سطر نصّي مدى من «رموز» الآيات بالترتيب: كلمات الآية 0..n-1 ثم رقمها n.
نصدّق على أن الأسطر تغطي كل كلمة من كل آية مرة واحدة بالترتيب، وأن صفحة كل آية توافق المجمع."""
import json, re, sqlite3, sys

src, layout_dir, out = sys.argv[1:4]
d = json.load(open(src))
NUM = re.compile(r'^[٠-٩]+$')
TAIL = re.compile(r'[\xa0 ]*[٠-٩]+$')


def skel(t):
    t = re.sub('[^ء-ي]', '', t)
    for a, b in (('أإآٱ', 'ا'), ('ى', 'ي'), ('ة', 'ه'), ('ؤ', 'و'), ('ئ', 'ي'), ('ء', '')):
        t = re.sub('[' + a + ']', b, t)
    return t


ayat = {(a['sora'], a['aya_no']): a for a in d}
words18 = {k: TAIL.sub('', a['aya_text']).strip().split(' ') for k, a in ayat.items()}

# أسطر QPC2: لكل آية، سطر كل كلمة من كلماتها وسطر رقمها
qwords = {}   # (s,a) -> [(line_key, text)]
qnum = {}     # (s,a) -> line_key
pages = {}
for p in range(1, 605):
    P = json.load(open(f'{layout_dir}/page-{p:03d}.json'))
    assert P['page'] == p
    rows = []
    for L in P['lines']:
        key = (p, L['line'])
        if L['type'] == 'surah-header':
            rows.append((L['line'], 'h', int(L['surah'])))
        elif L['type'] == 'basmala':
            rows.append((L['line'], 'b', 0))
        else:
            rows.append((L['line'], 't', 0))
            for w in L['words']:
                s, a, i = map(int, w['location'].split(':'))
                if NUM.match(w['word']):
                    qnum[(s, a)] = key
                    continue
                qwords.setdefault((s, a), []).append((key, w['word']))
                if re.search(r'\s[٠-٩]+$', w['word']):
                    qnum[(s, a)] = key
    pages[p] = rows

# سطر كل كلمة من كلمات المجمع: بالمقابلة المباشرة إن تساوى العدد، وإلا بمواضع الحروف
line_of = {}  # (s,a) -> [line_key per v18 word] + [line_key of number]
fixed = 0
for k, ws in words18.items():
    q = qwords[k]
    if len(q) == len(ws):
        lines = [x[0] for x in q]
    else:
        fixed += 1
        starts, pos = [], 0
        for key, t in q:
            starts.append((pos, key))
            pos += len(skel(TAIL.sub('', t)))
        total18 = sum(len(skel(w)) for w in ws)
        assert abs(pos - total18) <= 3, (k, pos, total18)
        lines, p18 = [], 0
        for w in ws:
            # منتصف الكلمة بنسبة طول الآية، فلا يضر اختلاف حرف في الرسم
            mid = (p18 + len(skel(w)) / 2) * pos / total18
            key = [kk for st, kk in starts if st <= mid][-1]
            lines.append(key)
            p18 += len(skel(w))
    assert k in qnum, k
    line_of[k] = lines + [qnum[k]]
    assert all(x[0] == ayat[k]['page'] for x in line_of[k]), ('page', k)
    assert line_of[k] == sorted(line_of[k]), ('order', k)

# مدى كل سطر نصّي
ranges = {}
for a in d:
    k = (a['sora'], a['aya_no'])
    for i, key in enumerate(line_of[k]):
        r = ranges.setdefault(key, [(a['id'], i), (a['id'], i)])
        r[1] = (a['id'], i)

db = sqlite3.connect(out)
db.executescript('''DROP TABLE IF EXISTS lines;
CREATE TABLE lines(page INTEGER NOT NULL, line INTEGER NOT NULL, kind TEXT NOT NULL, sura INTEGER NOT NULL DEFAULT 0,
  from_aya INTEGER NOT NULL DEFAULT 0, from_word INTEGER NOT NULL DEFAULT 0,
  to_aya INTEGER NOT NULL DEFAULT 0, to_word INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(page, line));''')
flat = [(p, line, kind, sura) for p, rows in pages.items() for line, kind, sura in rows]
n = 0
for i, (p, line, kind, sura) in enumerate(flat):
    if kind == 't':
        (fa, fw), (ta, tw) = ranges[(p, line)]
        row = (p, line, 't', 0, fa, fw, ta, tw)
    else:
        if kind == 'b':
            # البسملة لسورة أول آية بعدها (قد تكون ترويستها في آخر الصفحة السابقة)
            nxt = next(x for x in flat[i + 1:] if x[2] == 't')
            first = d[ranges[(nxt[0], nxt[1])][0][0] - 1]
            assert first['aya_no'] == 1 and first['page'] == p, (p, line)
            sura = first['sora']
        row = (p, line, kind, sura, 0, 0, 0, 0)
    db.execute('INSERT INTO lines VALUES(?,?,?,?,?,?,?,?)', row)
    n += 1
db.execute("INSERT OR REPLACE INTO meta VALUES('layout','أسطر مصحف المدينة (مجمع الملك فهد 1441، QPC V2) عن Quran.com عبر github.com/zonetecde/mushaf-layout')")
# كل الرموز مغطاة مرة واحدة بالترتيب
tok = []
for (p, line), ((fa, fw), (ta, tw)) in sorted(ranges.items()):
    tok.append((fa, fw, ta, tw))
prev = None
for fa, fw, ta, tw in tok:
    if prev:
        pa, pw = prev
        n_prev = len(words18[(d[pa - 1]['sora'], d[pa - 1]['aya_no'])])
        assert (fa, fw) == ((pa, pw + 1) if pw < n_prev else (pa + 1, 0)), (prev, fa, fw)
    prev = (ta, tw)
db.commit(); db.execute('VACUUM'); db.close()
print('ok lines', n, 'realigned ayat', fixed)
