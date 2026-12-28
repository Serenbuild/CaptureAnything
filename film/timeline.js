// 唯一的时间线：画面、配乐、音效、字幕都读这里。120 BPM，一拍 0.5 秒，一小节 2 秒。
export const BPM = 120, BEAT = .5, S16 = .125, DUR = 73;

// 换主题色一段：52–64 秒。后面的急停和片尾按原来的时刻写，整体顺延 LATE 秒。
export const THEME = 52, LATE = 12;
export const SKINS = [52, 54, 56, 58, 60];                // 玫瑰、晴光、墨影、松林，再回到玫瑰
export const TINTS = [60.5, 61, 61.5, 62, 62.5, 63, 63.5]; // 框选颜色：六个预设，最后回到跟随外观

// 字幕：英文在上，中文在下。n 是左侧的步骤数字。
export const CAPS = [
  { t0: 2.5, t1: 6.625, n: 1, en: 'One shortcut. The screen holds still.', zh: '按一下快捷键，画面就停住。' },
  { t0: 6.75, t1: 10.5, n: 2, en: 'Click a window, or drag your own.', zh: '点窗口框住，或自己拖。' },
  { t0: 10.75, t1: 15.5, n: 3, en: 'Drag across text to copy it.', zh: '划过文字，松手就复制。' },
  { t0: 16, t1: 21.5, n: 4, en: 'Press 1–9. Mark what matters.', zh: '按 1–9 选工具，画出重点。' },
  { t0: 22, t1: 25.5, n: 5, dark: true, en: 'Something private in there?', zh: '图里有隐私信息？' },
  { t0: 25.75, t1: 30, n: 5, dark: true, en: 'Press M to cover it. Check, then Return.', zh: '按 M 自动打码，看一眼再回车。' },
  { t0: 30.25, t1: 35.5, n: 6, en: 'Return copies it. Paste it anywhere.', zh: '回车复制，想贴哪里贴哪里。' },
  { t0: 36, t1: 41, n: 7, en: 'Too long for one screen? Press L and scroll.', zh: '一屏放不下？按 L，往下滚。' },
  { t0: 41.25, t1: 45.75, n: 7, en: 'Down or right, it joins into one image.', zh: '往下、往右，都能接成一张。' },
  { t0: 46, t1: 51.75, n: 8, en: 'Record it. Pin it. Lift the text out.', zh: '录屏、钉住、取字，点一下就行。' },
  { t0: 52.25, t1: 59.75, n: 9, en: 'Make it yours. Four themes, one click.', zh: '四款主题，一点就换。' },
  { t0: 59.75, t1: 64, n: 9, en: 'Pick a frame color, too.', zh: '框选的颜色也能单独挑。' },
  { t0: 52.375 + LATE, t1: 56 + LATE, big: true, en: 'Every capture stays on this Mac.', zh: '截图都留在这台 Mac 上。' },
  { t0: 56.25 + LATE, t1: DUR + 1, en: 'Your turn.', zh: '轮到你了。' },
];

export const SWEEP = Array.from({ length: 13 }, (_, k) => 11 + k * S16);          // 划字，一格一个音
export const SCROLL = Array.from({ length: 10 }, (_, k) => 37.5 + k * BEAT);      // 长图，一拍一段
export const HOPS = [[4, 'D'], [4.5, 'B'], [5, 'C'], [5.5, 'N']];
export const MARKS = { rect: 17, arrow: 18, oval: 19, one: 20, two: 20.5 };
export const SLAM = [27, 27.5];
export const CELLS = [46, 47, 48];

// 右下角的键帽：[出现, 消失, 键, 按下的时刻…]
export const KEYS = [
  [4, 6.25, ['⌥', '⌘', 'A']],
  [16, 17.25, ['1'], 16.5], [17.25, 18.25, ['3'], 17.5], [18.25, 19.25, ['2'], 18.5], [19.25, 21.5, ['7'], 19.5],
  [25.5, 28.25, ['M'], 26], [28.25, 30.25, ['↩'], 29, 30],
  [31.25, 33.5, ['⌘', 'V'], 32], [36, 36.75, ['⌥', '⌘', 'A'], 36.25], [36.75, 42, ['L'], 37],
];

const at = (type, times, extra = () => ({})) => [].concat(times).map((t, k) => ({ t, type, k, ...extra(k) }));
export const EV = [
  ...at('type', Array.from({ length: 13 }, (_, k) => k * S16)),
  ...at('cap', [1, 1.25, 1.5]), ...at('freeze', [2, 58.5 + LATE]),
  ...at('hop', HOPS.map(h => h[0])), ...at('click', [6, 13, 36.5, 42.5]), ...at('toolbar', [6.25, 36.625]),
  ...at('drag', [8, 9]), ...at('land', [8.5, 9.5]),
  ...at('push', [10.5, 13.5, 16, 31, 36]),
  ...at('sweep', SWEEP), ...at('ding', 13),
  ...at('key', KEYS.flatMap(k => k.slice(3)).filter(t => t !== 26 && t !== 29 && t !== 30 && t !== 32)),
  ...at('stroke', [16.5, 17.5, 18.5]), ...at('mark', Object.values(MARKS)),
  ...at('drop', 22), ...at('heart', [23, 24, 25]), ...at('mkey', 26), ...at('scan', 26), ...at('slam', SLAM),
  ...at('confirm', 29), ...at('copy', 30), ...at('paste', 32), ...at('typing', [33, 33.25, 33.5]), ...at('reply', 34),
  ...at('scroll', SCROLL), ...at('unroll', 42.5), ...at('reveal', 44), ...at('measure', 44.5),
  ...at('cell', CELLS), ...at('skin', SKINS), ...at('tint', TINTS),
  ...at('stop', 52 + LATE), ...at('corner', 53 + LATE), ...at('cap', [56, 56.25, 56.5].map(t => t + LATE)),
].sort((a, b) => a.t - b.t);
