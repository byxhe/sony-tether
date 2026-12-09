// Tether UI 편집용 덱: 화면마다 실제 dp 비율로 그린 목업. 모든 도형에 objectName을 붙여 둔다
// (예: "cover-portrait/topBar.autoSave") — 사용자가 고친 파일을 다시 읽을 때 원래 요소와 짝지을 수 있게.
const pptxgen = require('pptxgenjs');
const { applyTheme } = require(process.env.SKILL + '/scripts/apply_theme.js');

const PHOTO = process.env.PHOTO; // 샘플 사진 (라이브 뷰 프레임)
const OUT = process.env.OUT;

const T = {
  black: '000000', panel: '1B1B1D', card: '26262A', accent: 'FF8A3D', dim: '8E8E93', text: 'D0D0D0', white: 'FFFFFF',
  green: '4CD964', red: 'FF453A', heart: 'FF4D6D', star: 'FFCC00', line: '5A5A5E', slide: 'F2F2F4', ink: '1C1C1E',
};
const THEME = {
  name: 'Tether UI',
  headFontFace: 'Apple SD Gothic Neo',
  bodyFontFace: 'Apple SD Gothic Neo',
  colors: {
    dk1: T.ink, lt1: T.white, dk2: '3A3A3C', lt2: T.slide, accent1: T.accent, accent2: T.panel, accent3: T.card,
    accent4: T.green, accent5: T.heart, accent6: T.dim, hlink: T.accent, folHlink: T.dim,
  },
};

const pres = new pptxgen();
pres.layout = 'LAYOUT_WIDE'; // 13.333 x 7.5
pres.theme = { headFontFace: THEME.headFontFace, bodyFontFace: THEME.bodyFontFace };
pres.title = 'Tether UI 구조 (편집용)';

pres.defineSlideMaster({
  title: 'SCREEN',
  background: { color: T.slide },
  objects: [
    { placeholder: { options: { name: 'title', type: 'title', x: 0.5, y: 0.3, w: 12.3, h: 0.6, fontSize: 26, bold: true, color: T.ink, margin: 0, align: 'left' }, text: '' } },
    { placeholder: { options: { name: 'sub', type: 'body', x: 0.5, y: 0.88, w: 12.3, h: 0.4, fontSize: 13, color: '6E6E73', margin: 0, align: 'left', bullet: false }, text: '' } },
  ],
  slideNumber: { x: 12.5, y: 7.05, fontSize: 10, color: '8E8E93' },
});

let shapes = 0;
/** a phone/camera screen drawn at `scale` inches per dp, top-left at (x0, y0) inches; names are prefixed by `id` */
function screen(slide, id, x0, y0, wdp, hdp, scale) {
  const X = (v) => x0 + v * scale, L = (v) => v * scale, pt = (dp) => Math.max(5, dp * scale * 72);
  const api = {
    rect(name, x, y, w, h, o = {}) {
      shapes++;
      slide.addShape(o.radius ? pres.shapes.ROUNDED_RECTANGLE : pres.shapes.RECTANGLE, {
        x: X(x), y: y0 + L(y), w: L(w), h: L(h), objectName: `${id}/${name}`,
        fill: o.fill ? { color: o.fill, transparency: o.transparency || 0 } : { type: 'none' },
        line: o.line ? { color: o.line, width: o.lineW || 0.75 } : { type: 'none' },
        rectRadius: o.radius ? Math.min(0.5, (o.radius * scale) / Math.min(L(w), L(h))) : undefined,
      });
    },
    oval(name, x, y, w, h, o = {}) {
      shapes++;
      slide.addShape(pres.shapes.OVAL, {
        x: X(x), y: y0 + L(y), w: L(w), h: L(h), objectName: `${id}/${name}`,
        fill: o.fill ? { color: o.fill } : { type: 'none' }, line: o.line ? { color: o.line, width: o.lineW || 1.5 } : { type: 'none' },
      });
    },
    text(name, x, y, w, h, text, o = {}) {
      shapes++;
      slide.addText(text, {
        x: X(x), y: y0 + L(y), w: L(w), h: L(h), objectName: `${id}/${name}`, isTextBox: true, margin: 0,
        fontSize: pt(o.size || 12), color: o.color || T.white, bold: !!o.bold, align: o.align || 'left', valign: o.valign || 'middle',
        fill: o.fill ? { color: o.fill } : undefined, fit: 'none',
      });
    },
    chip(name, x, y, w, h, text, o = {}) {
      api.rect(name, x, y, w, h, { fill: o.fill, line: o.line, radius: h / 2 });
      api.text(name + '.label', x, y, w, h, text, { size: o.size || 12, color: o.color || T.white, bold: true, align: 'center' });
    },
    line(name, x1, y1, x2, y2, o = {}) {
      shapes++;
      slide.addShape(pres.shapes.LINE, {
        x: X(x1), y: y0 + L(y1), w: L(x2 - x1) || 0.001, h: L(y2 - y1) || 0.001, objectName: `${id}/${name}`,
        line: { color: o.color || T.line, width: o.width || 0.75 },
      });
    },
    photo(name, x, y, w, h) {
      shapes++;
      const square = Math.abs(w / h - 1.5) > 0.05; // a thumbnail tile: crop the 3:2 photo to fill it
      slide.addImage({ path: PHOTO, x: X(x), y: y0 + L(y), w: L(w), h: L(h), objectName: `${id}/${name}`,
        sizing: square ? { type: 'cover', w: L(w), h: L(h) } : undefined });
    },
    frame() {
      api.rect('screen', 0, 0, wdp, hdp, { fill: T.black, line: '3A3A3C', lineW: 1.5 });
    },
  };
  return api;
}

/** an annotation list beside a screen: what each named part is */
function notes(slide, x, y, w, items) {
  slide.addText(
    items.map(([k, v], i) => [
      { text: k, options: { bold: true, color: T.ink, breakLine: false } },
      { text: '  ' + v, options: { color: '48484A', breakLine: i < items.length - 1 } },
    ]).flat(),
    { x, y, w, h: 7.5 - y - 0.4, fontSize: 12, valign: 'top', isTextBox: true, margin: 0, paraSpaceAfter: 6, objectName: 'notes/legend' },
  );
}

// ---------------------------------------------------------------- shared phone parts (portrait / landscape)
function topBar(s, x, w, opts = {}) {
  s.rect('topBar', x, 0, w, 44, { fill: T.black });
  s.oval('topBar.dot', x + 12, 18, 8, 8, { fill: T.green });
  s.text('topBar.status', x + 28, 0, w - 200, 44, 'ILCE-6500 연결됨', { size: 13, color: T.text });
  s.chip('topBar.autoSave', x + w - 172, 10, 80, 24, '자동 저장 켬', { fill: '3A2618', line: T.accent, color: T.accent, size: 11 });
  s.chip('topBar.batchOriginals', x + w - 88, 10, 56, 24, '⬇ 원본 12', { fill: T.card, line: T.line, size: 11 });
  s.text('topBar.ipButton', x + w - 28, 10, 20, 24, '⇄', { size: 16, color: T.dim, align: 'center' });
  if (opts.notice) s.text('notice.previewSync', x + 12, 44, w - 24, 22, '◌  카메라 미리보기 12 / 40', { size: 12, color: T.dim });
}

function photoArea(s, x, y, w, h) {
  // the photo, 3:2, centred in its area
  let pw = w, ph = (w * 2) / 3;
  if (ph > h) { ph = h; pw = (h * 3) / 2; }
  s.photo('mainView.photo', x + (w - pw) / 2, y + (h - ph) / 2, pw, ph);
}

function photoBar(s, x, y, w) {
  s.rect('photoBar', x, y, w, 40, { fill: T.black });
  s.text('photoBar.name', x + 10, y, 120, 40, 'DSC00412', { size: 12, color: T.text });
  for (let i = 0; i < 5; i++) s.text(`photoBar.star${i + 1}`, x + w - 168 + i * 22, y + 8, 22, 24, i < 3 ? '★' : '☆', { size: 20, color: i < 3 ? T.star : '8A8A8E', align: 'center' });
  s.text('photoBar.heart', x + w - 56, y + 8, 24, 24, '♥', { size: 20, color: T.heart, align: 'center' });
  s.text('photoBar.fullscreen', x + w - 30, y + 8, 24, 24, '⤢', { size: 18, color: T.white, align: 'center' });
}

function cameraCard(s, x, y, w) {
  s.rect('cameraCard', x, y, w, 46, { fill: T.card, radius: 12 });
  s.text('cameraCard.mode', x + 6, y, 44, 46, 'M ▾', { size: 22, color: T.dim, align: 'center' });
  const cells = [['셔터', '1/250', true], ['조리개', 'F5.6', false], ['ISO', '400', false], ['노출', '±0.0', false], ['WB', 'Auto', false]];
  const cw = (w - 52) / cells.length;
  cells.forEach(([lab, val, on], i) => {
    const cx = x + 52 + i * cw;
    s.text(`cameraCard.${['ss', 'ap', 'iso', 'ev', 'wb'][i]}.label`, cx, y + 5, cw, 14, lab, { size: 10, color: on ? T.accent : T.dim, align: 'center' });
    s.text(`cameraCard.${['ss', 'ap', 'iso', 'ev', 'wb'][i]}.value`, cx, y + 19, cw, 22, val, { size: 16, color: on ? T.accent : T.white, bold: true, align: 'center' });
  });
}

function dial(s, x, y, w, h = 58) {
  s.rect('dial', x, y, w, h, { fill: T.card, radius: 12 });
  s.text('dial.title', x + 12, y + 3, 40, 14, '셔터', { size: 11, color: T.dim, bold: true });
  s.chip('dial.reset', x + 46, y + 3, 40, 14, 'AUTO', { line: T.accent, color: T.accent, size: 9 });
  s.text('dial.range', x + w - 112, y + 3, 100, 14, '30"  ~  1/4000', { size: 10, color: '8E8E93', align: 'right' });
  const mid = x + w / 2, labels = ['1/100', '1/125', '1/160', '1/200', '1/250', '1/320', '1/400', '1/500', '1/640'];
  labels.forEach((v, k) => {
    const off = (k - 4) * 44, cx = mid + off;
    if (Math.abs(off) > w / 2 - 20) return;
    const centre = k === 4;
    s.text(`dial.value${k - 4 >= 0 ? '+' : ''}${k - 4}`, cx - 30, y + h - (centre ? 40 : 30), 60, centre ? 22 : 16, v,
      { size: centre ? 19 : 12, color: centre ? T.accent : 'C8C8CD', bold: centre, align: 'center' });
    s.line(`dial.tick${k}`, cx, y + h - 12, cx, y + h - 2, { color: T.line });
  });
  s.text('dial.index', mid - 6, y + h - 12, 12, 10, '▲', { size: 9, color: T.accent, align: 'center' });
}

function buttonRow(s, x, y, w, shutter, withTools = true) {
  const items = withTools ? [50, 50, shutter, 50] : [50, shutter, 50];
  const gap = (w - items.reduce((a, b) => a + b, 0)) / (items.length + 1);
  let cx = x + gap;
  const names = withTools ? ['liveView', 'tools', 'shutter', 'gallery'] : ['liveView', 'shutter', 'gallery'];
  const glyph = { liveView: '◉', tools: '☰', gallery: '▦' };
  items.forEach((sz, i) => {
    const cy = y + (shutter - sz) / 2, n = names[i];
    if (n === 'shutter') {
      s.oval('buttons.shutter.ring', cx, cy, sz, sz, { line: 'BDBDBD', lineW: 2.5 });
      s.oval('buttons.shutter.disc', cx + 8, cy + 8, sz - 16, sz - 16, { fill: 'D6D6D6' });
    } else {
      s.oval(`buttons.${n}`, cx, cy, sz, sz, { fill: n === 'liveView' ? '3A2618' : T.card, line: n === 'liveView' ? T.accent : T.line, lineW: 1.5 });
      s.text(`buttons.${n}.icon`, cx, cy, sz, sz, glyph[n], { size: 20, color: n === 'liveView' ? T.accent : T.white, align: 'center' });
    }
    cx += sz + gap;
  });
}

function strip(s, x, y, w, h, thumb = 72) {
  s.rect('strip', x, y, w, h, { fill: T.panel });
  s.chip('strip.tabTether', x + 10, y + 6, 104, 22, 'Tether 사진 24', { fill: '3A2618', line: T.accent, color: T.accent, size: 11 });
  s.chip('strip.tabCard', x + 120, y + 6, 104, 22, '카메라 전체 412', { line: '4A4A4E', color: T.dim, size: 11 });
  const n = Math.floor((w - 20) / (thumb + 6));
  for (let i = 0; i < n; i++) {
    const tx = x + 10 + i * (thumb + 6);
    s.photo(`strip.thumb${i + 1}`, tx, y + 34, thumb, thumb);
    if (i === 0) s.rect('strip.thumb1.selected', tx - 2, y + 32, thumb + 4, thumb + 4, { line: T.accent, lineW: 2 });
    if (i === 1) s.text('strip.thumb2.heart', tx + thumb - 16, y + 36, 14, 14, '♥', { size: 12, color: T.heart, align: 'center' });
    if (i === 2) s.text('strip.thumb3.rating', tx + 4, y + 36, 40, 12, '★★★', { size: 9, color: T.star });
  }
}

// ---------------------------------------------------------------- slides
function addScreenSlide(title, sub, build, legend, notesText) {
  const slide = pres.addSlide({ masterName: 'SCREEN', sectionTitle: 'screens' });
  slide.addText(title, { placeholder: 'title' });
  slide.addText(sub, { placeholder: 'sub' });
  build(slide);
  notes(slide, legend.x, legend.y, legend.w, legend.items);
  if (notesText) slide.addNotes(notesText);
}

// 0. how to use
pres.addSection({ title: 'guide' });
{
  const slide = pres.addSlide({ masterName: 'SCREEN', sectionTitle: 'guide' });
  slide.addText('Tether UI 구조 — 편집용', { placeholder: 'title' });
  slide.addText('화면마다 실제 비율(dp)로 그렸어요. 고쳐서 이 파일 그대로 돌려주시면 바뀐 부분을 앱에 반영해요.', { placeholder: 'sub' });
  const steps = [
    ['옮기고 바꾸기', '도형과 글상자는 요소마다 따로예요. 끌어서 옮기고, 크기·색·글자·글꼴 크기를 바꾸면 그대로 읽어요.'],
    ['이름은 그대로', '선택 창(홈 → 정렬 → 선택 창)에 "cover-portrait/topBar.autoSave"처럼 이름이 있어요. 새 도형은 이름을 비워둬도 되고, 지운 요소는 "없애기"로 읽어요.'],
    ['말로 하는 건 메모로', '누르면 어떻게, 애니메이션 같은 건 슬라이드 메모나 화면 옆 글상자에 적어주세요. 손그림·캡처를 붙여도 돼요.'],
    ['색은 한 곳에서', '2번 슬라이드의 색·글자 크기를 바꾸면 앱 전체에 적용해요. 화면마다 따로 바꾼 색은 그 요소에만 적용해요.'],
  ];
  steps.forEach(([h, b], i) => {
    const y = 1.7 + i * 1.3;
    slide.addShape(pres.shapes.OVAL, { x: 0.6, y, w: 0.6, h: 0.6, fill: { color: T.accent }, line: { type: 'none' }, objectName: `guide/step${i + 1}.badge` });
    slide.addText(String(i + 1), { x: 0.6, y, w: 0.6, h: 0.6, fontSize: 20, bold: true, color: T.white, align: 'center', valign: 'middle', isTextBox: true, margin: 0, objectName: `guide/step${i + 1}.n` });
    slide.addText([{ text: h, options: { bold: true, fontSize: 18, color: T.ink, breakLine: true } }, { text: b, options: { fontSize: 14, color: '48484A' } }],
      { x: 1.45, y: y - 0.08, w: 6.6, h: 1.1, valign: 'top', isTextBox: true, margin: 0, objectName: `guide/step${i + 1}.text` });
  });
  const s = screen(slide, 'guide-preview', 9.2, 1.5, 360, 780, 0.0068);
  s.frame(); topBar(s, 0, 360, { notice: true }); photoArea(s, 0, 66, 360, 372); photoBar(s, 0, 438, 360);
  s.rect('controls', 0, 478, 360, 194, { fill: T.panel }); cameraCard(s, 10, 486, 340); dial(s, 10, 538, 340); buttonRow(s, 10, 602, 340, 66); strip(s, 0, 672, 360, 108);
}

// 1. design tokens
{
  const slide = pres.addSlide({ masterName: 'SCREEN', sectionTitle: 'guide' });
  slide.addText('디자인 기준', { placeholder: 'title' });
  slide.addText('여기 값을 바꾸면 앱 전체에 적용해요. 색은 사각형 채우기 색을, 글자 크기는 글상자의 숫자를 고쳐주세요.', { placeholder: 'sub' });
  const colors = [
    ['color.background', T.black, '화면 배경'], ['color.panel', T.panel, '조작부 배경'], ['color.card', T.card, '카드 배경'],
    ['color.accent', T.accent, '선택·강조 (주황)'], ['color.textDim', T.dim, '보조 글자'], ['color.text', T.text, '본문 글자'],
    ['color.connected', T.green, '연결됨 · 원본 받음'], ['color.disconnected', T.red, '끊김 · 라이브'], ['color.heart', T.heart, '하트'], ['color.star', T.star, '별점'],
  ];
  colors.forEach(([n, c, label], i) => {
    const col = i % 5, row = Math.floor(i / 5), x = 0.6 + col * 2.5, y = 1.6 + row * 1.7;
    slide.addShape(pres.shapes.ROUNDED_RECTANGLE, { x, y, w: 2.2, h: 0.9, fill: { color: c }, line: { color: 'C7C7CC', width: 0.75 }, rectRadius: 0.12, objectName: `tokens/${n}` });
    slide.addText([{ text: label, options: { bold: true, breakLine: true } }, { text: '#' + c, options: { color: '6E6E73' } }],
      { x, y: y + 0.95, w: 2.2, h: 0.55, fontSize: 12, color: T.ink, isTextBox: true, margin: 0, valign: 'top', objectName: `tokens/${n}.label` });
  });
  const type = [['type.status', 13, '상단 상태 글자'], ['type.cardValue', 16, '카메라 카드 값'], ['type.dialValue', 19, '다이얼 가운데 값'], ['type.caption', 12, '사진 이름 · 보조'], ['type.chip', 11, '버튼(칩) 글자']];
  slide.addText('글자 크기 (dp)', { x: 0.6, y: 5.15, w: 4, h: 0.35, fontSize: 16, bold: true, color: T.ink, isTextBox: true, margin: 0, objectName: 'tokens/type.title' });
  type.forEach(([n, size, label], i) => {
    slide.addText([{ text: String(size), options: { bold: true, fontSize: 22, color: T.accent, breakLine: true } }, { text: label, options: { fontSize: 12, color: '48484A' } }],
      { x: 0.6 + i * 2.5, y: 5.55, w: 2.2, h: 0.9, isTextBox: true, margin: 0, valign: 'top', objectName: `tokens/${n}` });
  });
  slide.addText('모서리 둥글기: 카드 12 · 칩 14 · 썸네일 6 (dp)', { x: 0.6, y: 6.6, w: 8, h: 0.35, fontSize: 13, color: '48484A', isTextBox: true, margin: 0, objectName: 'tokens/radius' });
}

pres.addSection({ title: 'screens' });

// 2. cover portrait
addScreenSlide('커버 화면 · 세로', '360 × 780 dp. 사진이 가로 폭을 다 쓰고, 조작부와 썸네일 줄은 아래에 있어요.', (slide) => {
  const s = screen(slide, 'cover-portrait', 0.7, 1.45, 360, 780, 0.0072);
  s.frame(); topBar(s, 0, 360, { notice: true }); photoArea(s, 0, 66, 360, 372); photoBar(s, 0, 438, 360);
  s.rect('controls', 0, 478, 360, 194, { fill: T.panel });
  cameraCard(s, 10, 486, 340); dial(s, 10, 538, 340); buttonRow(s, 10, 602, 340, 66); strip(s, 0, 672, 360, 108);
}, { x: 4.2, y: 1.5, w: 8.6, items: [
  ['topBar', '연결 점 · 상태 글자 · 자동 저장 · 원본 일괄 받기 · IP 입력'],
  ['notice', '백그라운드 미리보기 진행 (받는 중에만)'],
  ['mainView.photo', '최신 사진, 썸네일에서 고른 사진, 또는 라이브 뷰'],
  ['photoBar', '사진 이름 · 별점 · 하트 · 크게 보기 (고른 사진이면 앞에 "최신 사진으로/라이브 뷰로")'],
  ['cameraCard', '모드 ▾ · 셔터 · 조리개 · ISO · 노출 · WB. 누른 값이 주황, 모드상 못 바꾸는 값은 흐리게'],
  ['dial', '고른 값의 눈금자. 좌우로 쓸어 돌리기, 오른쪽 위 범위, 이름 옆 AUTO/±0/AWB'],
  ['buttons', '라이브 뷰 · 보조/촬영 모드 시트 · 셔터 · 사진첩'],
  ['strip', 'Tether 사진 / 카메라 전체 전환 + 썸네일 (고른 것 주황 테두리)'],
] }, '커버 화면 세로. LayoutBuilder: 높이 >= 너비이면 이 배치(내부 화면 세로도 같은 구조).');

// 3. cover landscape
addScreenSlide('커버 화면 · 가로', '780 × 360 dp. 위 왼쪽 사진, 위 오른쪽 조작부, 아래 썸네일 줄.', (slide) => {
  const s = screen(slide, 'cover-landscape', 0.7, 1.6, 780, 360, 0.0105);
  s.frame();
  const pw = 452;
  topBar(s, 0, pw); photoArea(s, 0, 44, pw, 176); photoBar(s, 0, 220, pw);
  s.rect('controls', pw, 0, 328, 260, { fill: T.panel });
  cameraCard(s, pw + 10, 8, 308); dial(s, pw + 10, 60, 308); buttonRow(s, pw + 10, 128, 308, 60);
  strip(s, 0, 260, 780, 100, 64);
}, { x: 0.7, y: 5.6, w: 12, items: [
  ['배치', '높이 < 520dp인 가로 화면. 조작부 폭 = 화면 폭의 42% (280~400dp), 넘치면 위아래로 스크롤'],
  ['그 외', '각 요소는 세로 화면과 같아요 (이름 접두어만 cover-landscape)'],
] });

// 4. inner portrait
addScreenSlide('내부 화면 · 세로', '약 760 × 840 dp. 커버 세로와 같은 구조로, 사진이 가로 폭을 다 써요.', (slide) => {
  const s = screen(slide, 'inner-portrait', 0.7, 1.45, 760, 840, 0.0068);
  s.frame(); topBar(s, 0, 760, { notice: true }); photoArea(s, 0, 66, 760, 432); photoBar(s, 0, 498, 760);
  s.rect('controls', 0, 538, 760, 194, { fill: T.panel });
  cameraCard(s, 10, 546, 740); dial(s, 10, 598, 740); buttonRow(s, 10, 662, 740, 66); strip(s, 0, 732, 760, 108);
}, { x: 6.2, y: 1.5, w: 6.6, items: [
  ['배치', '커버 세로와 같은 세로 배치. 폭이 넓어서 다이얼 눈금이 더 많이 보이고 썸네일도 더 들어가요'],
  ['고칠 거리 예시', '넓은 폭을 살려 카메라 카드를 두 줄로? 버튼을 사진 옆으로? 자유롭게 바꿔주세요'],
] });

// 5. inner landscape
addScreenSlide('내부 화면 · 가로', '약 840 × 760 dp. 왼쪽 조작 패널(300dp), 오른쪽 사진과 썸네일 줄.', (slide) => {
  const s = screen(slide, 'inner-landscape', 0.7, 1.45, 840, 760, 0.0072);
  s.frame();
  s.rect('panel', 0, 0, 300, 760, { fill: T.panel });
  s.text('panel.section.camera', 12, 6, 200, 30, '∨  카메라', { size: 15, bold: true });
  cameraCard(s, 12, 40, 276); dial(s, 12, 92, 276); buttonRow(s, 12, 158, 276, 78, false);
  s.line('panel.divider1', 12, 248, 288, 248, { color: '333336' });
  s.text('panel.section.assist', 12, 252, 200, 30, '∨  라이브 뷰 보조', { size: 15, bold: true });
  ['격자', '히스토그램', '피킹', '제브라', '마스크'].forEach((c, i) => s.chip(`panel.assist.${i}`, 12 + (i % 3) * 92, 288 + Math.floor(i / 3) * 30, 86, 24, c, { fill: T.card, size: 11 }));
  s.line('panel.divider2', 12, 350, 288, 350, { color: '333336' });
  s.text('panel.section.modes', 12, 354, 200, 30, '›  촬영 모드', { size: 15, bold: true });
  topBar(s, 300, 540); photoArea(s, 300, 44, 540, 556); photoBar(s, 300, 600, 540); strip(s, 300, 640, 540, 120);
}, { x: 7.0, y: 1.5, w: 5.8, items: [
  ['panel', '접었다 펴는 섹션: 카메라 / 라이브 뷰 보조 / 촬영 모드(셀프타이머·인터벌·브라케팅·수동 초점)'],
  ['오른쪽', '상단 줄 · 사진 · 사진 정보 줄 · 썸네일 줄'],
  ['폭', '패널 300dp. 더 줄이거나 오른쪽으로 옮기고 싶으면 그대로 옮겨주세요'],
] });

// 6. gallery
addScreenSlide('사진첩 (갤러리)', '사진첩 버튼으로 열려요. 위쪽 전환 · 그리드 · 카메라 전체에서는 선택 모드.', (slide) => {
  const s = screen(slide, 'gallery', 0.7, 1.45, 360, 780, 0.0072);
  s.frame();
  s.rect('appBar', 0, 0, 360, 56, { fill: T.black });
  s.text('appBar.back', 8, 14, 28, 28, '←', { size: 20, align: 'center' });
  s.chip('appBar.tabTether', 40, 16, 96, 26, 'Tether 사진 24', { line: '4A4A4E', color: T.dim, size: 11 });
  s.chip('appBar.tabCard', 142, 16, 104, 26, '카메라 전체 412', { fill: '3A2618', line: T.accent, color: T.accent, size: 11 });
  s.text('appBar.select', 252, 16, 36, 26, '선택', { size: 13, color: T.accent, align: 'center' });
  s.text('appBar.fetchAll', 290, 16, 66, 26, '전체 원본', { size: 13, color: T.accent, align: 'center' });
  for (let i = 0; i < 15; i++) {
    const col = i % 3, row = Math.floor(i / 3), tw = 118, x = 2 + col * (tw + 2), y = 58 + row * (tw + 2);
    s.photo(`grid.tile${i + 1}`, x, y, tw, tw);
    if (i % 4 === 0) s.text(`grid.tile${i + 1}.received`, x + tw - 20, y + tw - 20, 16, 16, '✔', { size: 13, color: T.green, align: 'center' });
    else if (i % 4 === 1) s.text(`grid.tile${i + 1}.previewOnly`, x + tw - 20, y + tw - 20, 16, 16, '👁', { size: 11, color: T.white, align: 'center' });
    if (i === 5 || i === 7) s.oval(`grid.tile${i + 1}.picked`, x + tw - 26, y + 6, 20, 20, { fill: T.accent });
  }
  s.rect('selectBar', 0, 716, 360, 64, { fill: T.panel });
  s.text('selectBar.count', 14, 716, 160, 64, '2장 선택', { size: 14 });
  s.chip('selectBar.fetch', 190, 732, 158, 32, '선택한 2장 원본 받기', { fill: T.accent, size: 12 });
}, { x: 4.2, y: 1.5, w: 8.6, items: [
  ['appBar', '뒤로 · Tether 사진 / 카메라 전체 · (카메라 전체일 때) 선택, 전체 원본 받기'],
  ['grid', '한 줄 3칸(넓은 화면은 더 많이). ✔ 원본 받음 · 👁 미리보기만 · 주황 원 = 선택됨 · 별점/하트 표시'],
  ['선택 모드', '길게 누르거나 "선택"으로 시작, 아래 줄에서 선택한 사진만 원본 받기'],
  ['누르면', 'Tether 사진 → 리뷰 모드, 카메라 전체 → 큰 미리보기(좌우로 넘기기, ↻ 회전, 원본 받기)'],
] });

// 7. review
addScreenSlide('리뷰 모드 (크게 보기)', '사진만 화면 가득. 한 번 탭하면 오른쪽에 정보 패널.', (slide) => {
  const s = screen(slide, 'review', 0.7, 1.45, 780, 360, 0.0105);
  s.frame(); photoArea(s, 0, 0, 780, 360);
  s.rect('infoPanel', 420, 0, 360, 360, { fill: '101010', transparency: 15 });
  s.text('infoPanel.name', 440, 16, 200, 26, 'DSC00412', { size: 20, bold: true });
  s.text('infoPanel.position', 440, 42, 200, 18, '3 / 24', { size: 13, color: T.dim });
  for (let i = 0; i < 5; i++) s.text(`infoPanel.star${i + 1}`, 440 + i * 30, 66, 28, 30, i < 3 ? '★' : '☆', { size: 26, color: i < 3 ? T.star : '8A8A8E' });
  s.text('infoPanel.rotate', 676, 66, 30, 30, '↻', { size: 22, align: 'center' });
  s.text('infoPanel.heart', 716, 66, 30, 30, '♥', { size: 24, color: T.heart, align: 'center' });
  const rows = [['레시피', 'Hasselblad HNCS Natural'], ['촬영 시각', '2026:10:15 21:04:11'], ['렌즈', 'E 16-50mm F3.5-5.6'], ['조리개', 'F5.6'], ['셔터', '1/250'], ['ISO', '400']];
  rows.forEach(([k, v], i) => {
    s.text(`infoPanel.row${i + 1}.label`, 440, 110 + i * 32, 90, 26, k, { size: 13, color: T.dim });
    s.text(`infoPanel.row${i + 1}.value`, 530, 110 + i * 32, 230, 26, v, { size: 14 });
  });
}, { x: 0.7, y: 5.55, w: 12, items: [
  ['제스처', '탭 = 정보 패널 열기/닫기 · 두 번 탭 = 확대 되돌리기 · 두 손가락 벌리기 = 확대 · 옆으로 쓸기 = 다음 사진'],
  ['infoPanel', '이름 · 위치 · 별점 · ↻ 회전 · 하트 · (미리보기면) 원본 받기 · EXIF(레시피, 시각, 카메라, 렌즈, 조리개, 셔터, ISO …)'],
] });

// 8. camera screen
addScreenSlide('카메라 화면 (Tether Cam)', 'a6500 LCD 640 × 480. 라이브 뷰 위에 상태 한 줄, 아래에 노출값.', (slide) => {
  const s = screen(slide, 'camera', 0.7, 1.45, 640, 480, 0.0098);
  s.frame(); s.photo('liveView', 0, 0, 640, 480);
  for (let k = 1; k <= 2; k++) { s.line(`grid.v${k}`, (640 * k) / 3, 0, (640 * k) / 3, 480, { color: 'FFFFFF', width: 0.5 }); s.line(`grid.h${k}`, 0, (480 * k) / 3, 640, (480 * k) / 3, { color: 'FFFFFF', width: 0.5 }); }
  s.rect('focusBox', 290, 210, 60, 60, { line: T.green, lineW: 2 });
  s.rect('status', 0, 0, 640, 34, { fill: '000000', transparency: 50 });
  s.text('status.connection', 14, 0, 420, 34, '● 내 폰  ·  폰 앱 연결됨', { size: 15, color: '80FF9A' });
  s.text('status.sent', 440, 0, 186, 34, '보낸 사진 3장', { size: 15, color: 'DDDDDD', align: 'right' });
  s.text('notice', 14, 398, 612, 24, 'DSC00412 원본 보냄 (11.2초)', { size: 13, color: 'E0E0E0' });
  s.rect('exposureBar', 0, 424, 640, 56, { fill: '000000', transparency: 37 });
  s.text('exposureBar.values', 14, 424, 400, 56, 'F5.6    1/250    ISO 400    ±0.0    WB AWB', { size: 19, bold: true });
  s.text('exposureBar.keys', 400, 424, 226, 56, '▲ 격자  ◀▶ ISO  ▼ 기록  MENU 종료', { size: 12, color: 'AAAAAA', align: 'right' });
}, { x: 7.4, y: 1.5, w: 5.4, items: [
  ['status', '와이파이 이름 · 폰 연결 상태 (한 줄) · 오른쪽에 보낸 사진 수'],
  ['grid / focusBox', '▲로 켜고 끄는 격자 · 반셔터 때 초점 박스 (흰색 → 초록/빨강)'],
  ['exposureBar', '노출값 줄과 버튼 안내. 그 위 한 줄은 최근 알림'],
  ['기록', '▼를 누르면 상세 기록이 화면 전체로 (여기엔 안 그렸어요)'],
  ['글꼴', '카메라 화면은 앱에 넣은 Noto Sans KR로 그려요'],
] });

pres.writeFile({ fileName: OUT }).then(async () => {
  await applyTheme(OUT, THEME);
  console.log(`wrote ${OUT} (${shapes} named shapes)`);
});
