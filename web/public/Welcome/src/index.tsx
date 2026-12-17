import React from 'react';
import { AbsoluteFill, Img, Composition, registerRoot, staticFile, useCurrentFrame } from 'remotion';

const ink = '#142E49',
  blue = '#215FC2',
  coral = '#EF755D',
  rust = '#BD4838',
  mint = '#237D70',
  grey = '#567083',
  paper = '#FEFAEF',
  white = '#FFFDF7',
  line = '#D0D6CD',
  sky = '#DFECFF';
const palette = [blue, mint, rust, ink];
const clamp = (x: number) => Math.max(0, Math.min(x, 1));
const ease = (x: number) => clamp(x) ** 2 * (3 - 2 * clamp(x));
const abs = (left: number, top: number, width: number, height: number): any => ({
  position: 'absolute',
  left,
  top,
  width,
  height,
});
const layer = (x: number, y: number, body: any, opacity = 1, scale = 1, rotate = 0, w = 1920, h = 1080) => opacity <= 0 ? null : (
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
// MotionSwift caches decoded PNGs. Keep static artwork out of the per-frame SVG parser.
const artwork = (name: string, x: number, y: number, w: number, h: number) => (
  <Img src={staticFile(name + '.png')} style={{ ...abs(x, y, w, h), objectFit: 'fill' }} />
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
    <>
      {artwork('arc-' + palette.indexOf(c), 0, 0, w + 12, 64)}
      {w > 36 && artwork('tip-' + palette.indexOf(c), w - 28, 0, 36, 64)}
    </>,
    1,
    1,
    a,
    w + 12,
    64,
  );
}
function node(x: number, y: number, s: string, i = 0, w = 300, h = 148, size = 45) {
  return (
    <>
      {artwork('node-' + i, x - w / 2, y - h / 2, w, h)}
      {note(x - w / 2, y, w, s, size, palette[i])}
    </>
  );
}
function cursor(x: number, y: number, s = '', c = blue) {
  return (
    <>
      {artwork('cursor-' + palette.indexOf(c), x, y, 55, 62)}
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
  return artwork('pencil', x - 6, y - 147, 191, 158);
}
function logo(x: number, y: number, p: number) {
  let d = '',
    a = 0,
    b = 0;
  for (let j = 0; j <= Math.ceil(155 * p); j++) {
    const q = Math.min(j / 155, p),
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
const paperDots = artwork('paper', 0, 0, 1920, 1080);
const words = ['Your ideas start here.','Sketch anything, on any device.','Turn an idea into an editable diagram.','Bring everyone onto the same canvas.']
const icon=(x:number,y:number,size:number)=><Img src={staticFile('icon.png')} style={abs(x-size/2,y-size/2,size,size)}/>
function introduction(t:number){
 const built=ease(t/2.7), reveal=ease((t-2.65)/0.7)
 return <>
  {layer(0,0,logo(766,240,built),1-reveal,1.16-.16*built)}
  {layer(0,0,icon(960,410,350),reveal,1.07-.07*reveal)}
  {layer(0,38*(1-reveal),label(0,710,1920,'FlowcyDraw',104,ink),reveal)}
  {layer(0,0,artwork('underline',740,777,445,23),ease((t-3.6)/.8))}
 </>
}
function draw(t:number, zh=false, slide=false){
 const p=ease((t-.4)/1.5),q=ease((t-2.1)/1.2),s=ease((t-3.4)/2)
 const x=390+240*p,y=342+145*p
 return <>
 {layer(-s*545,0,<>
  {rect(180,147,1050,660,ink,56)}
  {rect(198,165,1014,624,white,41)}
  {pill(470,198,457,'↖     □     ◇     ○     ↗     T')}
  {artwork('sketch',384,337,6+254*p,6+169*p)}
  {layer(0,0,note(390,416,240,(zh?'草图':'Sketch'),49,blue),ease((t-1.9)/.5))}
  {cursor(x+20,y+14)}
  {arrow(660,423,864,513,q,blue)}
  {layer(0,0,pencil(660+204*q,423+90*q),ease((t-1.95)/.3)*(1-ease((t-3.25)/.3)))}
  {layer(0,0,node(1015,515,(zh?'编辑':'Edit'),1,243,145,45),ease((t-3.1)/.55))}
  {rect(476,818,465,115,'#EEEEE7',18,grey,3)}
  {rect(485,825,447,96,white,16)}
  {frame(1380,100,1015,650,'FlowcyDraw')}
  {rect(1810,752,160,88,grey,8)}{rect(1680,826,415,19,ink,10)}
  {arrow(1150,498,1522,389,ease((t-3.8)/1.85),blue)}
  {layer(0,0,node(1685,378,(zh?'编辑':'Edit'),1),ease((t-5.2)/.7))}
  {arrow(1858,378,1992,378,ease((t-5.7)/.75),mint)}
  {layer(0,0,node(2160,378,(zh?'分享':'Share'),2),ease((t-6.35)/.7))}
 </>)}
 </>
}
function ask(t:number, zh=false, slide=false){
 const open=ease(t/.8),request=(zh?'画一个登录流程图':'Draw a sign-in flow'), move=ease((t-5.6)/1.2)
 const cy=530-move*140
 return <>
  {frame(110,105,1700,765,'FlowcyDraw')}
  {layer((1-open)*490,0,<>
   {rect(1340,177,464,684,'#F3F1FB',20)}
   {label(1375,237,360,(zh?'✧  智能助手':'✧  Agent'),42,ink,'left')}
   {pill(1374,282,205,'Apple',white,blue)}{label(1595,315,175,'Flowcy',30,grey)}
   {rect(1365,657,415,164,white,19,line,2)}
   {label(1386,705,390,request.slice(0,Math.floor(request.length*clamp((t-.75)/1.5))),31,ink,'left')}
   {rect(1698,744,56,56,blue,29)}{label(1698,774,56,'↑',36,white)}
   {layer(0,0,note(1365,493,414,(zh?'已添加 3 个可编辑步骤。':'Added 3 editable steps.'),30,mint),ease((t-4.8)/.5))}
  </>,open)}
  {layer(0,0,node(345,530,(zh?'登录':'Sign in'),0,269,144,42),ease((t-2.2)/.6))}
  {arrow(497,530,590,cy,ease((t-2.8)/.5),blue)}
  {layer(0,0,node(735,cy,(zh?'创建':'Create'),1,262,144,42),ease((t-3.12)/.6))}
  {arrow(883,cy,972,530,ease((t-3.64)/.45),mint)}
  {layer(0,0,node(1112,530,(zh?'分享':'Share'),2,247,144,42),ease((t-3.98)/.6))}
  {layer(0,0,<>{rect(590,cy-83,290,166,'transparent',3,'#8F78D5',3)}{[590,880].map(x=>[cy-83,cy+83].map(y=>rect(x-9,y-9,18,18,white,4,coral,4)))}{cursor(725+50*move,cy+12)}</>,ease((t-4.82)/.5))}
 </>
}
function together(t:number, zh=false, slide=false){
 const end=ease((t-4.55)/1.05)
 return <>
  {layer(0,-end*46,<>
   {frame(112,155,808,495,'FlowcyDraw')}{rect(455,650,133,118,grey,9)}{rect(320,751,411,15,ink,8)}
   {rect(963,198,552,586,ink,38)}{rect(978,213,522,556,white,26)}
   {rect(1550,250,256,509,ink,47)}{rect(1563,263,230,483,white,34)}{rect(1630,278,94,21,ink,10)}
   {[0,1,2].map((i)=>{const scale=[1,.62,.265][i],cx=[513,1240,1676][i],cy=[424,480,483][i];return layer(cx-960,cy-540,<>
      {node(709,540,(zh?'登录':'Sign in'),0,202,125,37)}
      {arrow(817,540,857,540,ease((t-.7)/.6))}
      {layer(0,0,node(965,540,(zh?'创建':'Create'),1,202,125,37),ease((t-1.1)/.6))}
      {arrow(1073,540,1115,540,ease((t-1.5)/.6))}
      {layer(0,0,node(1222,540,(zh?'分享':'Share'),2,202,125,37),ease((t-2)/.6))}
    </>,1,scale)})}
    {cursor(338+155*ease(t/1.4),323+103*ease(t/2),'Mia',blue)}
    {cursor(1030+173*ease((t-1)/1.4),570-90*ease((t-1)/1.5),'Jake',rust)}
    {cursor(1600+73*ease((t-1.7)/1.6),350+140*ease((t-1.8)/1.5),'Lila',mint)}
  </>,1-end,1-.28*end)}
  {layer(0,50*(1-end),<>{icon(960,351,336)}{label(0,601,1920,'FlowcyDraw',79)}{!slide && <>{rect(739,693,442,97,blue,50)}{label(739,743,442,'Start Drawing',42,white)}</>}</>,end,.9+.1*end)}
 </>
}
function Welcome(){
 const f=useCurrentFrame(),s=f/24,i=s<6?0:s<14?1:s<22?2:3,t=s-[0,6,14,22][i]
 const fade=(i===0?1:ease(t/.35))*(i===3?1:1-ease((t-(i===0?5.55:7.55))/.45))
 return <AbsoluteFill style={{backgroundColor:paper}}>{paperDots}
 {layer(0,24*(1-fade),[introduction,draw,ask,together][i](t),fade)}
 {rect(418,958,1084,82,paper,40)}
 {note(0,1000,1920,words[i],47,ink)}
 {rect(0,1071,s*64,9,blue)}
 </AbsoluteFill>
}

// Each onboarding page plays one original scene and holds its last frame.
// The sheet owns the accessible captions, progress and final action.
const slideFPS = 60;
const scenes = [introduction, draw, ask, together];
function slide(index:number, zh:boolean) {
  return function Slide() {
    const t = useCurrentFrame() / slideFPS;
    return <AbsoluteFill style={{backgroundColor:paper}}>{paperDots}
      {layer(0,65,scenes[index](t, zh, true))}
    </AbsoluteFill>;
  };
}
registerRoot(()=><>
  <Composition id="Welcome" component={Welcome} width={1920} height={1080} fps={24} durationInFrames={720}/>
  {scenes.map((_,i)=>[false,true].map(zh=>
    <Composition id={'Slide'+i+(zh?'CN':'')} component={slide(i,zh)} width={1920} height={1080} fps={slideFPS} durationInFrames={(i===0?6:8)*slideFPS}/>
  ))}
</>);
