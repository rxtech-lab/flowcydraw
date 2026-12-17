import React from 'react';
import { AbsoluteFill, Audio, Img, Composition, registerRoot, staticFile, useCurrentFrame } from 'remotion';
import { scenes } from './timing';

const ink = '#142E49',
  blue = '#215FC2',
  coral = '#EF755D',
  rust = '#BD4838',
  mint = '#237D70',
  grey = '#567083',
  paper = '#FEFAEF',
  white = '#FFFDF7',
  line = '#D0D6CD',
  sky = '#DFECFF',
  peach = '#FFE0CE',
  sea = '#D7F0E6',
  lilac = '#E6E1FA';
const palette = [blue, mint, rust, ink],
  wash = [sky, sea, peach, lilac];
const clamp = (x: number) => Math.max(0, Math.min(x, 1));
const ease = (x: number) => clamp(x) ** 2 * (3 - 2 * clamp(x));
const abs = (left: number, top: number, width: number, height: number): any => ({
  position: 'absolute',
  left,
  top,
  width,
  height,
});
const layer = (x: number, y: number, body: any, opacity = 1, scale = 1, rotate = 0, w = 1920, h = 1080) => (
  <div style={{ ...abs(x, y, w, h), opacity, transform: 'rotate(' + rotate + 'deg) scale(' + scale + ')' }}>
    {body}
  </div>
);
const rect = (x: number, y: number, w: number, h: number, bg: string, r = 0, edge = 'transparent', bw = 0) => (
  <div
    style={{
      ...abs(x, y, w, h),
      backgroundColor: bg,
      borderRadius: r,
      borderColor: edge,
      borderStyle: 'solid',
      borderWidth: bw,
    }}
  />
);
const label = (
  x: number,
  y: number,
  w: number,
  s: string,
  size = 36,
  color = ink,
  align = 'center',
  font = 'Avenir Next',
  weight = 600,
) => (
  <div
    style={{
      ...abs(x, y - size * 0.68, w, Math.ceil(size * 1.5)),
      fontFamily: font,
      fontSize: size,
      fontWeight: weight,
      color,
      textAlign: align,
      lineHeight: 1.32,
      whiteSpace: 'nowrap',
    }}
  >
    {s}
  </div>
);
const note = (x: number, y: number, w: number, s: string, size = 38, color = ink) =>
  label(x, y, w, s, size, color, 'center', 'Chalkboard SE', 400);
const svg = (x: number, y: number, w: number, h: number, body: string) => (
  <img
    style={{ ...abs(x, y, w, h), objectFit: 'contain' }}
    src={
      'data:image/svg+xml,' +
      encodeURIComponent(
        '<svg xmlns="http://www.w3.org/2000/svg" width="' +
          w +
          '" height="' +
          h +
          '" viewBox="0 0 ' +
          w +
          ' ' +
          h +
          '">' +
          body +
          '</svg>',
      )
    }
  />
);
const path = (d: string, c = ink, k = 5, fill = 'none') =>
  '<path d="' +
  d +
  '" stroke="' +
  c +
  '" stroke-width="' +
  k +
  '" stroke-linecap="round" stroke-linejoin="round" fill="' +
  fill +
  '"/>';
const stroke = (x: number, y: number, w: number, c = blue) =>
  svg(
    x,
    y,
    w,
    23,
    path('M5 14 Q' + w * 0.37 + ' 2 ' + (w - 5) + ' 11', c, 6) +
      path('M14 16 Q' + w * 0.67 + ' 6 ' + (w - 20) + ' 14', c, 2),
  );
function arrow(x: number, y: number, u: number, v: number, p = 1, c = ink) {
  if (p < 0.02) return null;
  const dx = (u - x) * p,
    dy = (v - y) * p,
    w = Math.ceil(Math.hypot(dx, dy)),
    a = (Math.atan2(dy, dx) * 180) / Math.PI;
  return layer(
    x + dx / 2 - w / 2 - 6,
    y + dy / 2 - 32,
    svg(
      0,
      0,
      w + 12,
      64,
      path('M7 32 Q' + w * 0.38 + ' 22 ' + (w + 4) + ' 32', c, 5) +
        path('M5 35 Q' + w * 0.58 + ' 25 ' + (w + 2) + ' 30', c, 2) +
        (w > 36 ? path('M' + (w - 20) + ' 15 L' + (w + 4) + ' 32 L' + (w - 21) + ' 44', c, 5) : ''),
    ),
    1,
    1,
    a,
    w + 12,
    64,
  );
}
function node(x: number, y: number, s: string, i = 0, w = 300, h = 148, size = 45) {
  const d =
    'M12 10 Q' +
    w * 0.43 +
    ' 5 ' +
    (w - 9) +
    ' 12 Q' +
    (w - 4) +
    ' ' +
    h * 0.4 +
    ' ' +
    (w - 12) +
    ' ' +
    (h - 10) +
    ' Q' +
    w * 0.55 +
    ' ' +
    (h - 3) +
    ' 11 ' +
    (h - 12) +
    ' Q4 ' +
    h * 0.43 +
    ' 12 10 Z';
  return (
    <>
      {svg(
        x - w / 2,
        y - h / 2,
        w,
        h,
        path(d, palette[i], 4, wash[i]) +
          path(
            'M7 13 L' + (w - 13) + ' 7 L' + (w - 7) + ' ' + (h - 7) + ' L8 ' + (h - 8) + ' Z',
            palette[i],
            2,
          ),
      )}
      {note(x - w / 2, y, w, s, size, palette[i])}
    </>
  );
}
function cursor(x: number, y: number, s = '', c = blue) {
  return (
    <>
      {svg(x, y, 55, 62, path('M4 4 L48 32 L28 35 L18 54 Z', white, 4, c))}
      {s && (
        <>
          {rect(x + 2, y + 58, 114, 49, c, 13)}
          {label(x + 2, y + 83, 114, s, 29, white)}
        </>
      )}
    </>
  );
}
function pencil(x: number, y: number) {
  return svg(
    x - 6,
    y - 147,
    191,
    158,
    path('M7 146 L33 102 L155 8 Q164 4 178 26 L53 126 Z', ink, 3, coral) +
      path('M7 146 L33 102 L53 126 Z', ink, 2, '#FFD7A5') +
      path('M7 146 L17 129 L24 137 Z', ink, 2, ink) +
      path('M42 105 L156 17', '#FFB69C', 5) +
      path('M139 22 L158 43', ink, 3),
  );
}
function logo(x: number, y: number, p: number) {
  let d = '',
    a = 0,
    b = 0;
  for (let j = 0; j <= Math.floor(155 * p); j++) {
    const q = j / 155,
      t = q * 8.67 + 1.35;
    a = 178 + Math.cos(t) * (133 - 52 * q) + Math.sin(t) * 44 + q * q * 55;
    b = 164 + Math.sin(t) * (131 - q * 70) - q * 20;
    d += (j ? 'L' : 'M') + a.toFixed(1) + ' ' + b.toFixed(1) + ' ';
  }
  return (
    <>
      {svg(x, y, 400, 360, path(d, blue, 25) + path(d, '#5088E3', 4))}
      {pencil(x + a, y + b)}
    </>
  );
}
function frame(x: number, y: number, w: number, h: number, title: string) {
  return (
    <>
      {rect(x + 9, y + 13, w, h, '#E4DFD1', 26)}
      {rect(x, y, w, h, white, 26, ink, 4)}
      {rect(x + 3, y + 68, w - 6, 2, line)}
      {[coral, '#EDBF63', mint].map((c, i) => rect(x + 25 + i * 29, y + 27, 17, 17, c, 9))}
      {label(x + 120, y + 36, w - 240, title, 27, grey)}
    </>
  );
}
function pill(x: number, y: number, w: number, s: string, bg = sky, c = blue) {
  return (
    <>
      {rect(x, y, w, 64, bg, 32)}
      {label(x, y + 33, w, s, 30, c)}
    </>
  );
}
const paperDots = svg(
  0,
  0,
  1920,
  1080,
  Array.from(
    { length: 46 * 25 },
    (_, i) =>
      '<circle cx="' +
      (15 + (i % 46) * 42) +
      '" cy="' +
      (16 + Math.floor(i / 46) * 42) +
      '" r="1.6" fill="#DEDCD0"/>',
  ).join(''),
);
function shot(i: number, t: number) {
  const sc = scenes[i],
    b = sc.beats;
  const E = (start: number, l = 0.82) => ease((t - start) / l),
    B = (j: number, l = 0.82, offset = 0) => E(b[j] + offset, l);
  const beat = b.reduce((n, v, j) => (t >= v - 0.15 ? j : n), 0);
  const float = Math.sin(t * 1.3) * 9,
    wave = Math.cos(0.84 * t) * 18;
  const pop = (at: number, body: any) => layer(0, 32 * (1 - E(at, 0.65)), body, E(at, 0.65));
  const draw = (x: number, y: number, u: number, v: number, at: number, c = ink) =>
    arrow(x, y, u, v, E(at, 1.1), c);
  const typed = (s: string, at: number, length = 1.8) =>
    s.slice(0, Math.round(s.length * clamp((t - at) / length)));
  const chapter =
    i < 6 ? 'THE CANVAS' : i < 10 ? 'THE AGENT' : i < 13 ? 'THE FILE' : i < 20 ? 'THE ROOM' : 'THE RELEASE';
  const page = ('0' + (i + 1)).slice(-2);
  let body: any = null,
    footer = '';
  if (i === 0 || i === 25) {
    const end = i === 25,
      m = end ? B(2, 1.6, 1.9) : B(1, 2.15, 1.35),
      y = 463 + m * 206;
    body = (
      <>
        {logo(215, 163, E(0.05, 2.2))}
        {pop(0.27, label(143, 586, 780, 'FlowcyDraw', 112, ink, 'left', 'Avenir Next', 700))}
        {pop(
          0.64,
          label(
            150,
            696,
            765,
            end ? 'The next test starts here.' : 'Implementation plan   /   v5',
            40,
            blue,
            'left',
          ),
        )}
        {frame(895, 212, 900, 615, 'First Visit')}
        {pop(0.8, node(1115, 463, 'Sign in', 0, 273))}
        {pop(1.45, node(1562, y, end && t > b[2] ? typed('Create', b[2], 1.2) : 'New file', 2, 289))}
        {draw(1256, 463, 1411, y, 2.2)}
        {pop(3.4, cursor(1595 + wave, y + 36 + float, '', mint))}
        {pop(b[2], stroke(1051, 767, 600, coral))}
      </>
    );
    footer = end ? 'One drawing. Still yours to edit.' : 'What happens to the arrow when the box moves?';
  }
  if (i === 1) {
    const a = B(1, 1.3),
      k = B(3, 2.3);
    body = (
      <>
        {frame(251, 290, 1418, 538, 'First Visit   /   Browser')}
        {node(586, 519, 'Sign in', 0, 358, 166, 53)}
        {arrow(778, 519, 1104, 585 - 103 * k)}
        {node(
          1296,
          585 - 103 * k,
          t < b[1] + 0.5 ? 'New file' : typed('Create', b[1] + 0.5, 1.6),
          2,
          350,
          169,
          54,
        )}
        {a > 0 && rect(1107, 485 - 103 * k, 377, 202, 'transparent', 9, '#9A85D9', 4)}
        {cursor(884 + 456 * a + wave, 380 + 221 * a - 103 * k + float, 'Mia', mint)}
        {pop(b[2], pill(451, 704, 397, 'Screenshot   /   fixed', '#E9EAE8', grey))}
        {pop(b[3], pill(880, 704, 488, 'Drawing   /   editable', sea, mint))}
      </>
    );
    footer = 'Can a colleague edit the label in a browser?';
  }
  if (i === 2) {
    const m = B(1, 2),
      z = B(3, 1.3);
    body = (
      <>
        {frame(185, 282, 1550, 567, 'FlowcyDraw    /    Documents')}
        {label(253, 433, 600, 'Recents', 36, grey, 'left')}
        {rect(253, 488, 661, 284, sky, 23, blue, 3)}
        {node(417, 587, 'Sign in', 0, 208, 103, 31)}
        {arrow(530, 587, 643, 587)}
        {node(754, 587, 'Create', 2, 211, 103, 31)}
        {label(275, 705, 624, 'First Visit.excalidraw', 41)}
        {['New Drawing', 'Import a File', 'Join a Room'].map((s, j) =>
          pop(1.8 + j * 0.5, pill(1062, 430 + j * 100, 528, s, j === 0 ? blue : sky, j === 0 ? white : ink)),
        )}
        {pop(b[2], note(980, 771, 656, 'Personal work needs no account.', 32, mint))}
        {z > 0 &&
          layer(
            0,
            50 * (1 - z),
            <>
              {rect(990, 378, 695, 345, white, 24, ink, 3)}
              {label(990, 444, 695, 'Save First Visit', 39)}
              {pill(1040, 511, 594, 'On My Mac')}
              {pill(1040, 604, 594, 'iCloud Drive', sea, mint)}
            </>,
            z,
          )}
        {cursor(520 + 797 * m + wave, 575 - 112 * m + 173 * z + float)}
      </>
    );
    footer = 'Choose where the original lives.';
  }
  if (i === 3 || i === 4) {
    const test = i === 4,
      drag = test ? E(1, 3) - B(3, 1) + B(3, 3, 2.6) * 0.64 : E(0.7, 3) * (1 - B(1, 1));
    let d = '';
    for (let j = 0; j <= Math.ceil(drag * 130); j++)
      d += (j ? 'L' : 'M') + (j * 5 + 12) + ' ' + (110 + Math.sin(j * 0.085) * 65 - j * 0.31) + ' ';
    const move = test ? 0 : B(2, 2.6),
      zoom = test ? 0 : B(3, 2.7);
    body = (
      <>
        {rect(142, 282, 1076, 566, ink, 49)}
        {rect(164, 304, 1032, 522, white, 31)}
        {layer(
          0,
          0,
          <>
            {node(493 + 233 * move, 480, 'Sign in', 0, 259, 123, 37)}
            {arrow(630 + 233 * move, 480, 842 + 105 * move, 556)}
            {rect(856 + move * 105, 556, 12, 12, coral, 6)}
          </>,
          1,
          1 + zoom * 0.36,
          0,
          1445,
          960,
        )}
        {drag > 0 && svg(315, 592, 690, 217, path(d, test ? rust : blue, 10))}
        {test
          ? pencil(327 + 650 * drag, 702 + Math.sin(drag * 11.05) * 65 - drag * 40)
          : cursor(
              327 + 650 * drag + move * 395 + wave * (1 - move),
              702 + Math.sin(drag * 11.05) * 65 - drag * 40 - move * 222,
            )}
        {(test
          ? ['Pencil', 'Position • time • pressure', 'Shared editor', 'Interrupt & resume']
          : ['Trackpad drag', 'Undo once', 'Two fingers to pan', 'Pinch to zoom']
        ).map((s, j) =>
          pop(
            j === 0 ? 0 : b[j] - 0.7,
            <>
              {rect(1300, 357 + j * 120, 457, 90, beat === j ? ink : white, 19, line, 2)}
              {label(1300, 402 + j * 120, 457, s, 32, beat === j ? white : grey)}
            </>,
          ),
        )}
        {test &&
          pop(
            b[3] + 1,
            <>
              {rect(921, 314, 265, 500, lilac, 25)}
              {label(921, 370, 265, 'Agent', 34)}
              {[0, 1, 2].map((j) => rect(955, 450 + j * 73, 183 - j * 15, 15, '#B4ACDC', 7))}
            </>,
          )}
      </>
    );
    footer = test ? 'A new gesture must start cleanly.' : 'One continuous stroke should undo in one step.';
  }
  if (i === 5) {
    const a = B(2, 1),
      z = B(3, 1),
      sheet = B(3, 1.2, 1.4) - B(3, 1, 3.5);
    const x = 238 + 130 * a + 380 * z,
      w = 1444 - 260 * a - 760 * z;
    body = (
      <>
        {rect(x, 277, w, 586, ink, 30 + z * 12)}
        {rect(x + 16, 293, w - 32, 554, white, 22)}
        {pill(x + 46, 326, 265, z > 0.65 ? 'iPhone' : a > 0.6 ? 'iPad' : 'Mac')}
        {node(x + 210, 495, 'Sign in', 0, 231, 102, 34)}
        {arrow(x + 210 + 116 * (1 - z), 506 + 51 * z, x + w - 543 + 330 * z - 113 * (1 - z), 648 - 52 * z)}
        {node(x + w - 543 + 330 * z, 648, 'Create', 2, 223, 104, 34)}
        {z < 1 &&
          layer(
            0,
            0,
            <>
              {rect(x + w - 324, 308, 292, 515, lilac, 20)}
              {label(x + w - 324, 375, 292, 'Agent', 39)}
              {pill(x + w - 305, 702, 250, 'Ask…', white, grey)}
            </>,
            a * (1 - z),
          )}
        {sheet > 0.04 && (
          <>
            {rect(x + 17, 824 - sheet * 279, w - 34, sheet * 279 + 23, lilac, 20)}
            {sheet > 0.5 && label(x, 871 - sheet * 240, w, 'Ask the agent', 36)}
          </>
        )}
        {z < 0.95 && cursor(x + 283 + wave, 508 + float)}
      </>
    );
    footer = [
      'A flexible workspace',
      'Each Mac window has its own undo history.',
      'An inspector beside the iPad canvas',
      'An expandable sheet on iPhone',
    ][beat];
  }
  if (i === 6 || i === 7) {
    const demo = i === 7,
      k = demo ? B(0, 2.3) - B(1, 1.4) : 0;
    const op = demo ? 1 - B(2, 1.25) : 1,
      yy = demo ? 460 : 605;
    const X = demo ? 1480 - 520 * k : 1480,
      Y = demo ? 460 + 277 * k : 605;
    body = (
      <>
        {!demo && (
          <>
            {rect(218, 306, 1484, 142, lilac, 33)}
            {label(261, 373, 188, 'Agent', 39, blue, 'left')}
            {label(
              453,
              373,
              1215,
              typed('Show sign-in, document creation and sharing.', b[1], 3.2),
              42,
              ink,
              'left',
            )}
          </>
        )}
        {layer(
          0,
          0,
          <>
            {pop(demo ? -1 : b[2], node(439, yy, 'Sign in', 0, 350, 161, 53))}
            {pop(demo ? -1 : b[2] + 0.76, node(960, yy, 'Create', 1, 350, 161, 53))}
            {pop(demo ? -1 : b[2] + 1.49, node(X, Y, 'Share', 2, 350, 161, 53))}
            {draw(620, yy, 777, yy, demo ? -2 : b[3] - 0.75)}
            {draw(1142 - 182 * k, yy + 88 * k, X - 182 * (1 - k), Y - 88 * k, demo ? -2 : b[3] + 0.28)}
            {demo && cursor(X + 72 + wave, Y + 27 + float)}
          </>,
          op,
        )}
        {demo
          ? pop(
              b[2] + 0.7,
              <>
                {pill(708, 373, 504, 'Agent action undone', sea, mint)}
                {['Current drawing', 'Proposed edit', 'Room role'].map((s, j) =>
                  pop(b[3] + j * 0.85, node(445 + j * 516, 626, s, j, 433, 146, 41)),
                )}
                {draw(669, 627, 734, 627, b[3] + 0.8)}
                {draw(1185, 627, 1251, 627, b[3] + 1.6)}
              </>,
            )
          : pop(b[3], note(0, 787, 1920, 'Three shapes, two bound arrows', 40, blue))}
      </>
    );
    footer = demo
      ? [
          'Move the shape. Its connection follows.',
          'Undo the move.',
          'Undo the whole diagram.',
          'Check every command before applying it.',
        ][beat]
      : 'The assistant returns objects you can edit.';
  }
  // Document and device symbols are drawn from the same line work as the canvas.
  const file = (x: number, y: number, s: string, c = blue) => (
    <>
      {svg(
        x - 109,
        y - 133,
        218,
        266,
        path('M14 12 L139 9 L204 74 L207 250 L12 256 Z', c, 5, white) +
          path('M139 11 L138 76 L203 74', c, 4, sky) +
          path('M47 121 L166 117 M47 151 L132 152 M47 182 L154 181', c, 6),
      )}
      {label(x - 260, y + 185, 520, s, 35, c)}
    </>
  );
  const key = (x: number, y: number, c = mint) =>
    svg(
      x,
      y,
      161,
      96,
      '<circle cx="46" cy="47" r="34" fill="none" stroke="' +
        c +
        '" stroke-width="14"/>' +
        path('M85 47 L147 47 L147 68 M122 48 L122 62', c, 14),
    );
  if (i === 8) {
    const sel = beat === 0 ? 0 : beat === 1 ? 0 : 1;
    body = (
      <>
        {['Apple Intelligence', 'Local model', 'Flowcy'].map((s, j) =>
          pop(
            0.18 + j * 0.32,
            <>
              {rect(177, 333 + j * 168, 645, 131, sel === j ? ink : white, 25, line, 2)}
              {rect(216, 377 + j * 168, 40, 40, [sky, sea, peach][j], 20)}
              {label(294, 398 + j * 168, 516, s, 43, sel === j ? white : grey, 'left')}
            </>,
          ),
        )}
        {frame(925, 306, 814, 505, sel ? 'Apple silicon   /   Mac' : 'Eligible device   /   Offline')}
        {sel === 0 ? (
          <>
            {pop(1, node(1111, 532, 'Sign in', 0, 261, 136, 42))}
            {pop(1.6, node(1541, 532, 'Create', 1, 261, 136, 42))}
            {draw(1248, 532, 1403, 532, b[1])}
            {pop(b[1] + 2, pill(1126, 661, 418, 'Offline tool test', lilac, ink))}
            {cursor(1523 + wave, 566 + float)}
          </>
        ) : (
          <>
            {label(949, 492, 766, 'Complete checkpoint', 47)}
            {rect(1032, 560, 590, 26, sea, 13)}
            {rect(1032, 560, 590 * B(2, 3.6), 26, mint, 13)}
            {note(
              944,
              677,
              775,
              beat === 3 ? 'Verify before loading' : 'Downloading   ' + Math.round(100 * B(2, 3.6)) + '%',
              38,
              mint,
            )}
          </>
        )}
      </>
    );
    footer =
      beat === 3
        ? 'A local failure never switches to the cloud automatically.'
        : 'Choose where the drawing is processed.';
  }
  if (i === 9) {
    const z = B(3, 1);
    body = (
      <>
        {frame(208, 279, 1504, 582, 'Agent   /   Flowcy')}
        {label(282, 442, 611, 'First Visit', 50, ink, 'left')}
        {note(254, 533, 625, typed('Add a step after Create…', 0.5, 3), 38)}
        {pill(278, 641, 460, t < 3 ? 'Sign in' : 'Return to draft', blue, white)}
        {rect(913, 411, 3, 377, line)}
        {['5 hours', '7 days', '30 days'].map((s, j) =>
          pop(
            b[1] + j * 0.7,
            <>
              {label(1006, 430 + 123 * j, 329, s, 33, grey, 'left')}
              {rect(1006, 480 + 123 * j, 550, 23, '#EBEBE4', 12)}
              {rect(1006, 480 + 123 * j, [178, 369, 281][j] * E(b[1] + j * 0.7, 1.5), 23, palette[j], 12)}
            </>,
          ),
        )}
        {beat < 3 && cursor(537 + wave, 686 + float)}
        {z > 0 &&
          layer(
            0,
            66 * (1 - z),
            <>
              {rect(497, 393, 926, 420, ink, 36)}
              {label(497, 485, 926, 'Share this selection with Flowcy?', 44, white)}
              {label(497, 564, 926, 'The remote model can read these shapes.', 35, sky)}
              {pill(612, 658, 296, 'Cancel', white, ink)}
              {pill(975, 658, 332, 'Allow once', peach, rust)}
              {cursor(1151 + wave, 690 + float)}
            </>,
            z,
          )}
      </>
    );
    footer = [
      'Sign in without losing the request.',
      'Illustrative usage across three time windows',
      'Selecting a provider sends no drawing.',
      'Each room request needs its own approval.',
    ][beat];
  }
  if (i === 10) {
    const y = 525 + B(2, 2.1) * 98;
    body = (
      <>
        {frame(156, 306, 931, 531, 'First Visit.excalidraw')}
        {node(376, 525, 'Sign in', 0, 293)}
        {node(867, y, 'Create', 1, 293)}
        {pop(b[1], pill(284, 664, 182, 'ID   17'))}
        {pop(b[1] + 0.8, pill(777, 755, 182, 'ID   24', sea, mint))}
        {draw(531, 525, 711, y, 1)}
        {['Element IDs', 'Binding   17 → 24', 'Seed   621', 'Unknown fields'].map((s, j) =>
          pop(
            [b[1], b[2], b[2] + 2, b[3]][j],
            <>
              {rect(1194, 344 + j * 123, 515, 96, wash[j], 22)}
              {label(1237, 393 + j * 123, 452, s, 38, palette[j], 'left')}
            </>,
          ),
        )}
        {cursor(870 + wave, y + 35 + float, '', mint)}
      </>
    );
    footer = 'The file carries the relationships behind the picture.';
  }
  if (i === 11) {
    const z = B(2, 1);
    body = (
      <>
        {file(343, 527, 'Original')}
        {draw(495, 531, 807, 531, 0.7)}
        {pop(1.5, file(960, 527, 'Saved drawing', mint))}
        {draw(1123, 531, 1419, 531, b[1])}
        {pop(
          b[1] + 0.5,
          <>
            {node(1590, 491 + 90 * B(1, 2, 1.7), 'Create', 2, 296)}
            {label(1350, 712, 480, 'Excalidraw', 39, rust)}
            {cursor(1590 + wave, 538 + 90 * B(1, 2, 1.7) + float)}
          </>,
        )}
        {pop(2.5, pill(691, 289, 536, t < 4 ? 'Save untouched' : 'Edit a single label', sea, mint))}
        {z > 0 &&
          layer(
            0,
            34 * (1 - z),
            <>
              {rect(537, 303, 846, 536, ink, 35)}
              {label(537, 404, 846, 'Protected view', 62, white)}
              {label(537, 515, 846, 'Some properties cannot be saved safely.', 34, sky)}
              {note(537, 605, 846, 'Autosave paused', 40, peach)}
              {pill(733, 711, 454, 'Save a Copy', white, blue)}
              {cursor(1046 + wave, 743 + float)}
            </>,
            z,
          )}
      </>
    );
    footer =
      beat === 2
        ? 'Preserve the original whenever a save could lose data.'
        : 'Reopen the file upstream and edit again.';
  }
  if (i === 12) {
    const m = B(1, 2.6);
    body = (
      <>
        {file(938 - 495 * m, 534, 'Offline edit')}
        {pop(b[1], layer(0, 0, file(938 + 510 * m, 534, 'iCloud edit', rust), B(1, 1, 0.68)))}
        {pop(
          b[2],
          <>
            {rect(709, 392, 473, 260, sea, 36)}
            {note(709, 521, 473, 'Keep both', 61, mint)}
          </>,
        )}
        {draw(581, 522, 688, 522, b[2])}
        {draw(1310, 522, 1202, 522, b[2])}
        {pop(
          b[3],
          <>
            {pill(225, 795, 438, 'Developer ID   /   Mac')}
            {pill(1235, 795, 438, 'TestFlight   /   iPad', peach, rust)}
            {arrow(678, 825, 1216, 825, B(3, 2), mint)}
            {rect(675 + 495 * B(3, 3, 2.2), 802, 34, 34, mint, 17)}
          </>,
        )}
      </>
    );
    footer = 'Prove the exchange with signed builds on both devices.';
  }
  if (i === 13) {
    const q = B(3, 3.3, 1.6);
    body = (
      <>
        {file(323, 515, 'Private file')}
        {draw(482, 515, 722, 515, b[1])}
        {pop(
          b[1],
          <>
            {frame(751, 310, 478, 436, 'Live room')}
            {node(987, 544, 'First Visit', 1, 337, 150)}
            {cursor(1024 + wave, 592 + float, 'Mia', mint)}
          </>,
        )}
        {pop(
          b[2],
          <>
            {rect(1466, 364, 206, 206, peach, 103)}
            {note(1466, 463, 206, 'J', 99, rust)}
            {label(1348, 649, 443, q > 0.98 ? 'Jake joins' : 'Jake requests access', 36)}
            {draw(1448, 456, 1249, 456, b[2], rust)}
          </>,
        )}
        {pop(b[3], key(1070 + 414 * q, 700 + float))}
        {pop(b[3] + 5.2, pill(756, 800, 475, 'Approved device', sea, mint))}
      </>
    );
    footer = [
      'Start live collaboration',
      'Room edits stay separate from the original.',
      'The invitation only starts an access request.',
      'An approved device delivers the encrypted room key.',
    ][beat];
  }
  if (i === 14) {
    body = (
      <>
        {rect(320, 254, 369, 618, ink, 51)}
        {rect(334, 268, 341, 590, white, 41)}
        {rect(451, 280, 105, 24, ink, 12)}
        {label(334, 371, 341, 'First Visit', 41)}
        {node(504, 503, 'Create', 1, 225, 116, 36)}
        {cursor(524 + wave, 508 + float, 'Jake', rust)}
        {pill(360, 727, 288, 'Join room', blue, white)}
        {label(858, 374, 822, 'iPhone App Clip', 68, ink, 'left')}
        {['Basic drawing & selection', 'Annotations & live cursors', 'AI models excluded'].map((s, j) =>
          pop(
            b[1] + j * 1.3,
            <>
              {rect(858, 479 + j * 84, 28, 28, palette[j], 14)}
              {label(924, 494 + j * 84, 820, s, 41, grey, 'left')}
            </>,
          ),
        )}
        {pop(b[2], pill(858, 761, 728, 'Initial budget   /   15 MB uncompressed', lilac, ink))}
      </>
    );
    footer =
      beat === 3
        ? 'If a scene is too complex, open it in the browser.'
        : 'Join an encrypted room without installing the full app.';
  }
  if (i === 15) {
    const p = B(1, 4.2),
      m = B(0, 2.2);
    body = (
      <>
        {node(331, 403 + 137 * m, 'Create', 0, 287, 139, 43)}
        {cursor(372 + wave, 458 + 137 * m + float, 'Mia')}
        {draw(491, 541, 658, 541, b[1])}
        {pop(b[1] + 0.8, node(810, 541, 'Go', 1, 273))}
        {draw(964, 541, 1117, 541, b[2])}
        {pop(b[2], node(1273, 541, 'Turso', 2, 274))}
        {draw(1427, 541, 1532, 541, b[3])}
        {pop(b[3], node(1670, 541, 'Redis', 3, 237))}
        {pop(b[1], key(323 + p * 406, 309 + float))}
        {pop(b[1] + 1.5, note(580, 714, 460, 'Role + key version', 36, mint))}
        {pop(b[2] + 0.9, pill(1113, 680, 308, 'Store #42', peach, rust))}
        {pop(
          b[3] + 0.8,
          <>
            {pill(1520, 680, 307, 'Broadcast', lilac, ink)}
            {[0, 1, 2].map((j) =>
              rect(1642 + j * 34, 400 - B(3, 2, 0.9 + j * 0.25) * 120, 20, 20, palette[j], 10),
            )}
          </>,
        )}
      </>
    );
    footer = [
      'Mia drags a box.',
      'The client encrypts each edit before sending.',
      'Store the numbered change before confirming it.',
      'Notify the other editors over WebSockets.',
    ][beat];
  }
  if (i === 16) {
    const k = B(1, 2.3),
      sync = B(3, 1.1);
    body = (
      <>
        {label(141, 414, 374, 'Jake', 46, ink, 'left')}
        {[41, 42, 43].map((n, j) =>
          pop(
            0.25 + j * 0.5,
            <>
              {rect(595 + j * 267, 320, 215, 180, j === 1 && k < 1 ? paper : wash[j], 22, palette[j], 4)}
              {note(595 + j * 267, 409, 215, j === 1 && k < 1 ? '?' : String(n), 82, palette[j])}
            </>,
          ),
        )}
        {pop(
          b[1] - 0.3,
          <>
            {pill(139, 708, 339, 'Turso history', ink, white)}
            {[41, 42, 43].map((n, j) => node(700 + j * 267, 729, String(n), j, 195, 124, 49))}
          </>,
        )}
        {k < 1 && k > 0 && node(967, 729 - 320 * k, '42', 1, 203, 131, 57)}
        {t > b[2] &&
          t < b[3] &&
          layer(-B(2, 1.6) * 119, 0, node(1613, 414, '43', 2, 173, 129, 49), 1 - B(2, 0.7, 1.4))}
        {sync > 0 &&
          layer(
            0,
            40 * (1 - sync),
            <>
              {rect(98, 268, 1724, 580, ink, 43)}
              {[0, 1, 2, 3, 4].map((j) => (
                <>
                  {label(190 + j * 322, 382, 260, 'Client ' + (j + 1), 35, white)}
                  {rect(189 + j * 322, 466, 262, 225, white, 25)}
                  {node(319 + j * 322, 539, 'Create', t > b[3] + 1.4 + j * 0.62 ? 0 : j % 3, 210, 91, 31)}
                  {note(
                    196 + j * 322,
                    629,
                    248,
                    t > b[3] + 1.4 + j * 0.62
                      ? '41   42   43'
                      : ['41   ·   43', '42   41   ·', '43   41   42'][j % 3],
                    30,
                  )}
                  {pop(b[3] + 1.4 + j * 0.62, rect(309 + j * 322, 749, 29, 29, sea, 15))}
                </>
              ))}
            </>,
            sync,
          )}
      </>
    );
    footer = [
      'A gap in the sequence',
      'Fetch 42 even after the room goes quiet.',
      'Ignore a repeated change.',
      'Test all five clients for the same final drawing.',
    ][beat];
  }
  if (i === 17) {
    const m = B(0, 2.5),
      a = B(1, 1),
      r = B(3, 1.5),
      tie = beat === 2;
    body = (
      <>
        {frame(193, 292, 1534, 550, 'First Visit    /    Edit history')}
        {node(550, 489 + 105 * m, a > 0.6 ? 'Create' : 'Sign in', 0, 318)}
        {node(1372, 593 - 99 * m, t > 2 ? 'Create' : 'New file', 1, 318)}
        {a < 1 && arrow(717, 489 + 105 * m, 1199, 593 - 99 * m)}
        {cursor(608 + wave, 531 + 105 * m + float, 'Mia')}
        {cursor(1420 + wave, 621 - 99 * m + float, 'Jake', mint)}
        {a > 0 &&
          layer(
            0,
            20 * (1 - a),
            <>
              {pill(343, 407, 422, tie ? 'v8   /   nonce 12' : 'Version 8')}
              {pill(1170, 745, 413, tie ? 'v8   /   nonce 35' : 'Version 7', sea, mint)}
              {note(721, 550, 472, tie ? 'Lower nonce' : 'Higher version', 39)}
              {arrow(1046, 620, 788, 620, a, blue)}
            </>,
            a,
          )}
        {r > 0 &&
          layer(
            0,
            0,
            <>
              {rect(210, 370, 1498, 449, white, 22)}
              {node(541, 534, 'Deleted', 2, 320)}
              {stroke(393, 527, 297, ink)}
              {note(294, 713, 499, 'Room history', 39)}
              {draw(740, 532, 1127, 532, b[3] + 1)}
              {pop(
                b[3] + 2,
                <>
                  {node(1350, 532, 'Copy', 1, 363)}
                  {note(1060, 713, 580, 'Jake’s recovered edit', 38, mint)}
                  {cursor(1415 + wave, 566 + float, '', mint)}
                </>,
              )}
            </>,
            r,
          )}
      </>
    );
    footer = [
      'Keep edits to different shapes.',
      'Resolve competing edits by version.',
      'Break ties with the lower version nonce.',
      'Recover the offline edit as a separate element.',
    ][beat];
  }
  if (i === 18) {
    const lock = B(0, 2.8),
      reset = B(1, 2),
      review = B(3, 1.25);
    body = (
      <>
        {[0, 1, 2].map((j) => (
          <>
            {rect(249 + j * 547, 346, 322, 314, j === 2 && lock === 1 ? '#EBE8DF' : wash[j], 42)}
            {label(249 + j * 547, 428, 322, ['Mia', 'Lila', 'Jake'][j], 53, palette[j])}
            {j === 2
              ? layer(0, 74 * lock, key(328 + j * 547, 501, ink), 1 - lock)
              : key(328 + j * 547, 501 + float, reset > 0.6 ? mint : ink)}
            {j === 2 && pop(2.2, pill(1380, 519, 249, 'Revoked', peach, rust))}
            {j < 2 && pop(b[1], pill(287 + j * 547, 706, 243, reset < 1 ? 'Paused' : 'New key', sea, mint))}
          </>
        ))}
        {review > 0 &&
          layer(
            0,
            37 * (1 - review),
            <>
              {rect(175, 293, 1570, 552, ink, 38)}
              {key(888, 360, peach)}
              {label(200, 550, 1520, 'What if every device loses its key?', 59, white)}
              {pop(b[3] + 2.9, label(238, 673, 1444, 'The server alone cannot recover the drawing.', 41, sky))}
              {pop(b[3] + 4.1, stroke(541, 731, 842, coral))}
            </>,
            review,
          )}
      </>
    );
    footer = [
      'Revoke access and disconnect active sessions.',
      'Pause writes while the room key changes.',
      'Previously viewed content stays on the device.',
      'Review encrypted recovery before launch.',
    ][beat];
  }
  if (i === 19) {
    const z = B(2, 1);
    body = (
      <>
        {layer(
          0,
          0,
          <>
            {node(374, 544, 'Live room', 0, 379, 190, 53)}
            {draw(570, 543, 1078, 392, 0.9)}
            {draw(570, 543, 1078, 685, 2.45)}
            {pop(1.7, node(1377, 394, 'Save as new', 1, 567, 155))}
            {pop(3, node(1377, 684, 'Update original', 2, 567, 155))}
            {pop(b[1], pill(1068, 792, 617, 'Check for conflicts before replacing', peach, rust))}
            {cursor(1511 + wave, 411 + 258 * B(1, 1.1) + float)}
          </>,
          1 - z,
        )}
        {['.excalidraw', 'PDF', 'PNG   /   SVG'].map((s, j) =>
          pop(
            [b[2], b[3], b[3] + 2][j],
            <>
              {file(388 + j * 566, 495 + float, s, palette[j])}
              {pill(200 + j * 566, 772, 376, ['Design team', 'Meeting', 'Website'][j], wash[j], palette[j])}
            </>,
          ),
        )}
      </>
    );
    footer = beat >= 2 ? 'Choose the format for the next person.' : 'Decide what happens to your private file.';
  }
  if (i === 20) {
    const h = B(2, 3.8);
    body = (
      <>
        {[0, 1].map((j) =>
          pop(
            j ? b[1] + 0.6 : 0,
            <>
              {frame(160 + 844 * j, 297, 755, 551, j ? 'Native   /   Swift' : 'Web   /   Reference')}
              {node(536 + j * 844, 577, '', 0, 510, 277)}
              {Array.from({ length: 18 }, (_, k) =>
                k < Math.ceil(18 * h)
                  ? svg(308 + j * 844 + k * 24, 467, 69, 224, path('M63 7 L6 216', blue, 2))
                  : null,
              )}
              {pop(b[2], pill(387 + j * 844, 743, 302, 'Seed   621'))}
              {pop(
                b[3] - 0.5,
                <>
                  {rect(380 + j * 844, 489, 310, 167, white, 25)}
                  {note(377 + j * 844, 538, 320, 'Create a', 43)}
                  {note(377 + j * 844, 608, 320, 'document', 43)}
                </>,
              )}
            </>,
          ),
        )}
        {cursor(300 + 434 * E(1, 3) + 845 * B(1, 3.6) + wave, 618 + float)}
      </>
    );
    footer = [
      'Capture a reproducible reference drawing.',
      'Pin the editor, fonts and dependencies.',
      'Compare geometry, double strokes and fill angles.',
      'Measure line breaks and text bounds.',
    ][beat];
  }
  if (i === 21) {
    body = (
      <>
        {[0.5, 1, 2].map((v, j) =>
          pop(
            0.25 + j * 1.35,
            <>
              {node(393 + j * 553, 504, 'A', j, 191 * v + 18, 118 * v + 20, 43 * v)}
              {label(191 + j * 553, 703, 404, String(100 * v) + '%', 39, palette[j])}
            </>,
          ),
        )}
        {['Visual', 'Document', 'Interaction'].map((s, j) =>
          pop([b[1], b[2], b[3]][j], pill(194 + j * 553, 782, 399, s, wash[j], palette[j])),
        )}
        {beat >= 1 && cursor(390 + (beat - 1) * 553 + wave, 557 + float, '', ink)}
      </>
    );
    footer = [
      'Check the same geometry at three zoom levels.',
      'Reopen, export and compare again.',
      'Are the shapes and connections still editable?',
      'Do drag, shortcuts and undo behave the same way?',
    ][beat];
  }
  if (i === 22) {
    const stage = 1 + Math.floor(2 * B(1, 4.2) + B(2, 3.7) + 6 * B(3, 5.2) + 3 * B(3, 1.7, 5));
    body = (
      <>
        {[
          'Foundation',
          'Apple tests',
          'Reference',
          'Prototype',
          'Engine',
          'Documents',
          'Platform UI',
          'Live rooms',
          'Agent',
          'App Clip',
          'Branding',
          'Distribution',
          'Parity review',
        ].map((s, j) => {
          const x = j < 7 ? 211 + 249 * j : 335 + 249 * (12 - j),
            y = j < 7 ? 403 : 708;
          return pop(
            0.04 * j,
            <>
              {j !== 6 &&
                j !== 12 &&
                rect(x + (j < 7 ? 55 : -194), y - 4, 140, 7, j < stage - 1 ? mint : line, 3)}
              {rect(
                x - 57,
                y - 57,
                114,
                114,
                j === stage - 1 ? blue : j < stage ? sea : white,
                57,
                j < stage ? mint : line,
                3,
              )}
              {label(x - 57, y + 1, 114, String(j + 1), 43, j === stage - 1 ? white : ink)}
              {label(x - 118, y + 105, 236, s, 30, ink)}
            </>,
          );
        })}
        {svg(
          1641,
          392,
          243,
          353,
          path('M127 10 C261 34 275 302 9 314', grey, 4) + path('M34 295 L9 314 L37 331', grey, 4),
        )}
      </>
    );
    footer = [
      'Thirteen phases, ending in a compatibility review',
      'Build the Apple, web and Go projects independently.',
      'Try a real trackpad before scaling up the editor.',
      'Engine and files first, then rooms, AI and App Clip.',
    ][beat];
  }
  if (i === 23) {
    const panel = [6.45, 8.58, 10.49].filter((at) => t > at).length;
    body = (
      <>
        {['Welcome', 'Draw', 'Ask AI', 'Collaborate'].map((s, j) => {
          const a = 1 + 0.085 * (E([0, 6.45, 8.58, 10.49][j], 0.45) - E([6.45, 8.58, 10.49, 12.75][j], 0.45));
          return pop(
            0.14 + j * 0.48,
            layer(
              125 + j * 425,
              322,
              <>
                {rect(0, 0, 390, 391, white, 14, j === panel ? blue : line, 4)}
                <Img
                  src={staticFile('reference' + j + '.jpg')}
                  style={{ ...abs(7, 7, 376, 376), objectFit: 'contain' }}
                />
                {label(0, 450, 390, s, 37, j === panel ? blue : ink)}
                {note(0, 511, 390, ['0–6 s', '6–14 s', '14–22 s', '22–30 s'][j], 29, grey)}
              </>,
              1,
              a,
              0,
              390,
              392,
            ),
          );
        })}
      </>
    );
    footer =
      beat === 3
        ? 'Skip, replay with captions, or use four stills for Reduce Motion.'
        : 'The proposed welcome film, in four storyboard frames';
  }
  if (i === 24) {
    const z = B(3, 1);
    body = (
      <>
        {['Mac', 'iPhone & iPad', 'Web'].map((s, j) =>
          pop(
            b[j] - 0.4,
            <>
              {rect(172, 300 + j * 185, 1576, 149, wash[j], 31)}
              {label(233, 375 + j * 185, 433, s, 45, palette[j], 'left')}
              {label(
                712,
                375 + j * 185,
                928,
                [
                  'Notarized DMG   /   Sparkle update',
                  'Xcode Cloud   /   TestFlight',
                  'Kubernetes   /   Restart and rollback',
                ][j],
                41,
                ink,
                'left',
              )}
              {rect(712, 425 + j * 185, 844 * B(j, 3.65), 6, palette[j], 3)}
            </>,
          ),
        )}
        {z > 0 &&
          layer(
            0,
            22 * (1 - z),
            <>
              {rect(400, 353, 1120, 427, ink, 44)}
              {label(400, 453, 1120, 'After the rollback', 52, white)}
              {[41, 42, 43].map((v, j) =>
                pop(b[3] + 0.5 + j * 0.3, node(685 + j * 275, 618, String(v), j, 204, 138, 58)),
              )}
            </>,
            z,
          )}
      </>
    );
    footer =
      beat === 3
        ? 'Verify every confirmed change after recovery.'
        : 'Each release path needs a real installation or deployment test.';
  }

  return (
    <>
      {i > 0 && i < 25 && (
        <>
          {label(105, 86, 860, 'FLOWCYDRAW     /     ' + chapter, 27, blue, 'left')}
          {label(102, 175, 1700, sc.title, 76, ink, 'left', 'Avenir Next', 700)}
          {label(1540, 86, 265, 'PLAN  V5     /     ' + page, 27, grey, 'right')}
          {stroke(105, 225, 175, coral)}
        </>
      )}
      {body}
      {footer && (
        <>
          {rect(100, 912, 1720, 2, line)}
          {note(60, 971, 1800, footer, 39, ink)}
        </>
      )}
    </>
  );
}
function Film() {
  const f = useCurrentFrame(),
    s = f / 24,
    i = scenes.findIndex((sc) => sc.end > s),
    sc = scenes[i],
    t = s - sc.start;
  const r = i === 0 ? 1 : ease(t / 0.45),
    exit = i === 25 ? 0 : ease((s - sc.end + 0.43) / 0.43);
  return (
    <AbsoluteFill style={{ backgroundColor: paper }}>
      {paperDots}
      {layer((1 - r) * 68 - exit * 68, 0, shot(i, t), r * (1 - exit))}
      {rect(0, 1069, (1920 * s) / scenes[scenes.length - 1].end, 11, blue)}
      {rect((1920 * s) / scenes[scenes.length - 1].end - 8, 1069, 16, 11, coral)}
      <Audio src={staticFile('Voice.wav')} />
      <Audio src={staticFile('Score.wav')} />
    </AbsoluteFill>
  );
}
registerRoot(() => (
  <Composition id="FirstVisit" component={Film} width={1920} height={1080} fps={24} durationInFrames={Math.round(scenes[scenes.length - 1].end * 24)} />
));
