// What the terminal shows, for page.js to draw. Output is lines that can't change any more, then a live part: the
// line being written, or, once a program that takes keys moves the cursor, a grid of cells as large as the page
const blank = () => ({ c: " ", a: 0 });

// how many columns character c takes, as width.wa has it
function width(c) {
  const n = c.codePointAt(0);
  if (n < 0x300) return 1;
  if (
    n <= 0x36f ||
    (n >= 0x200b && n <= 0x200f) ||
    (n >= 0x20d0 && n <= 0x20ff) ||
    (n >= 0xfe00 && n <= 0xfe0f)
  )
    return 0;
  return (n >= 0x1100 && n <= 0x115f) ||
    (n >= 0x2e80 && n <= 0xa4cf) ||
    (n >= 0xac00 && n <= 0xd7a3) ||
    (n >= 0xf900 && n <= 0xfaff) ||
    (n >= 0xfe30 && n <= 0xfe6f) ||
    (n >= 0xff00 && n <= 0xff60) ||
    (n >= 0xffe0 && n <= 0xffe6) ||
    (n >= 0x1f300 && n <= 0x1faff) ||
    (n >= 0x20000 && n <= 0x3fffd)
    ? 2
    : 1;
}

const plain = (row) =>
  row
    .map((x) => x.c)
    .join("")
    .trimEnd();

export class Term {
  constructor(rows = 24, cols = 80) {
    this.size(rows, cols);
    // lines done since the last take(), & whether what was before them goes
    this.done = [];
    this.cleared = false;
    // the live line, or the grid's rows
    this.line = [];
    this.grid = null;
    this.r = this.c = 0;
    // 1 bold, 4 underlined, 7 standout, as bits
    this.attr = 0;
    // the columns tabs go to, once a program has set them. null is every 8
    this.stops = null;
    // a program takes each key
    this.raw = false;
    // an escape whose end hasn't come
    this.rest = "";
  }

  size(rows, cols) {
    this.rows = Math.max(rows, 2);
    this.cols = Math.max(cols, 8);
    if (!this.grid) return;
    // what fits stays till the program draws it again
    this.grid = Array.from({ length: this.rows }, (_, i) =>
      Array.from({ length: this.cols }, (_, k) => this.grid[i]?.[k] ?? blank()),
    );
    this.r = Math.min(this.r, this.rows - 1);
    this.c = Math.min(this.c, this.cols - 1);
  }

  // a program changed the modes. When it no longer takes keys, what it drew stays as plain lines
  setRaw(on) {
    if (this.raw && !on) this.leave();
    this.raw = on;
  }

  leave() {
    if (!this.grid) return;
    const rows = this.grid;
    const at = this.r;
    this.grid = null;
    let n = rows.length;
    while (n > at + 1 && !plain(rows[n - 1])) n--;
    for (const row of rows.slice(0, n - 1)) this.done.push(plain(row));
    this.line = rows[n - 1];
    while (this.line.length > this.c && this.line.at(-1).c === " ")
      this.line.pop();
    if (n - 1 !== at) this.c = this.line.length;
  }

  enter() {
    if (this.grid) return;
    if (this.line.length) this.newline();
    this.grid = Array.from({ length: this.rows }, () =>
      Array.from({ length: this.cols }, blank),
    );
    this.r = this.c = 0;
  }

  newline() {
    if (!this.grid) {
      this.done.push(this.line.map((x) => x.c).join(""));
      this.line = [];
      this.c = 0;
    } else if (this.r < this.grid.length - 1) this.r++;
    else {
      this.done.push(plain(this.grid.shift()));
      this.grid.push(Array.from({ length: this.cols }, blank));
    }
  }

  put(ch) {
    const w = width(ch);
    if (this.grid && this.c + w > this.cols) {
      this.c = 0;
      this.newline();
    }
    const row = this.grid ? this.grid[this.r] : this.line;
    if (!w) {
      // a mark goes on the character before
      let i = this.c - 1;
      while (i > 0 && !row[i]?.c) i--;
      if (row[i]) row[i] = { ...row[i], c: row[i].c + ch };
      return;
    }
    while (row.length < this.c) row.push(blank());
    // writing on half of a wide one takes both
    if (row[this.c]?.c === "") row[this.c - 1] = blank();
    if (row[this.c + w]?.c === "") row[this.c + w] = blank();
    row[this.c++] = { c: ch, a: this.attr };
    if (w === 2) row[this.c++] = { c: "", a: this.attr };
  }

  escape(args, k) {
    const n = args.replace("?", "").split(";").map(Number);
    if (k === "m") {
      for (const x of n) {
        if (!x) this.attr = 0;
        else if (x < 8) this.attr |= 1 << x;
        else if (x > 20 && x < 28) this.attr &= ~(x === 22 ? 6 : 1 << (x - 20));
      }
    } else if (k === "g") {
      // 3 takes out all tab stops, 0 the one here
      if (n[0] === 3) this.stops = [];
      else if (!n[0]) this.stops = this.eights().filter((x) => x !== this.c);
    } else if (k === "K") {
      const row = this.grid ? this.grid[this.r] : this.line;
      if (this.grid) for (let i = this.c; i < row.length; i++) row[i] = blank();
      else row.length = Math.min(row.length, this.c);
    } else if (k === "J" && n[0] === 2 && !this.raw) {
      // clearing the screen clears it all
      this.done = [];
      this.cleared = true;
      this.line = [];
      this.c = 0;
    } else if (this.raw && (k === "H" || k === "J")) {
      this.enter();
      if (k === "H") {
        this.r = Math.min(Math.max(n[0], 1), this.grid.length) - 1;
        this.c = Math.min(Math.max(n[1] || 1, 1), this.cols) - 1;
      } else {
        if (n[0] !== 2) this.escape("", "K");
        for (let i = n[0] === 2 ? 0 : this.r + 1; i < this.grid.length; i++)
          this.grid[i] = Array.from({ length: this.cols }, blank);
      }
    }
  }

  // all the stops there are
  eights() {
    return (
      this.stops ??
      Array.from({ length: Math.ceil(this.cols / 8) }, (_, i) => i * 8)
    );
  }

  // where a tab goes from here. Past the last stop it is the last column
  tab() {
    if (!this.stops) return this.c + 8 - (this.c % 8);
    return (
      this.stops.find((x) => x > this.c) ?? Math.max(this.cols - 1, this.c)
    );
  }

  write(s) {
    s = this.rest + s;
    this.rest = "";
    for (let i = 0; i < s.length; ) {
      const ch = String.fromCodePoint(s.codePointAt(i));
      if (ch === "\x1b") {
        const m = /^\x1b(?:\[([0-9;?]*)[ -/]*([@-~])|[@-Z\\-_a-z0-9=>])/.exec(
          s.slice(i, i + 40),
        );
        if (!m) {
          // the rest of it may still come
          if (s.length - i < 40) {
            this.rest = s.slice(i);
            return;
          }
          i++;
          continue;
        }
        if (m[2]) this.escape(m[1], m[2]);
        else if (m[0] === "\x1bH")
          this.stops = [...new Set([...this.eights(), this.c])].sort(
            (a, b) => a - b,
          );
        else if (m[0] === "\x1bc") {
          this.stops = null;
          this.attr = 0;
          this.escape("2", "J");
        }
        i += m[0].length;
        continue;
      }
      i += ch.length;
      if (ch === "\n") {
        this.newline();
        this.c = 0;
      } else if (ch === "\r") this.c = 0;
      else if (ch === "\b")
        this.c = Math.max(
          Math.min(this.c, this.grid ? this.cols - 1 : this.c) - 1,
          0,
        );
      else if (ch === "\t") {
        const to = this.grid ? Math.min(this.tab(), this.cols - 1) : this.tab();
        if (this.grid || this.c < this.line.length) this.c = to;
        // kept, so it can be copied, with the columns it takes after it
        else {
          this.line.push({ c: "\t", a: this.attr });
          while (this.line.length < to) this.line.push({ c: "", a: 0 });
          this.c = to;
        }
      } else if (ch >= " " && ch !== "\x7f") this.put(ch);
    }
  }

  // What to draw: the lines done since the last time, whether those from before go, & the live part, as rows of
  // [text, attr, whether the cursor's there]
  take() {
    const done = this.done.map((l) => l + "\n").join("");
    const cleared = this.cleared;
    this.done = [];
    this.cleared = false;
    const rows = (this.grid ?? [this.line]).map((row, i) => {
      const parts = [];
      const cursor =
        this.raw && (!this.grid || i === this.r)
          ? Math.min(this.c, this.grid ? this.cols - 1 : this.c)
          : -1;
      const len = Math.max(row.length, cursor + 1);
      for (let j = 0; j < len; j++) {
        const { c, a } = row[j] ?? blank();
        const last = parts.at(-1);
        if (last && last[1] === a && !last[2] && j !== cursor) last[0] += c;
        else parts.push([j === cursor ? c || " " : c, a, j === cursor]);
      }
      return parts;
    });
    return { done, cleared, rows };
  }
}
