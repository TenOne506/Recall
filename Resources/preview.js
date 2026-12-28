"use strict";
const md = window.markdownit({html:false, breaks:true, linkify:false});
const escapeHTML = md.utils.escapeHtml;
md.renderer.rules.image = (ts, i) => escapeHTML(ts[i].content);
md.inline.ruler.before("link", "citation", (s, silent) => {
  if (!s.src.startsWith("[[", s.pos)) return false;
  const hit = s.src.slice(s.pos).match(/^\[\[([0-9a-f-]{36})(?:#page=([1-9]\d{0,8}))?\|([^\]\n]+)\]\]/i);
  if (!hit) return false;
  if (!silent) s.push("citation", "", 0).meta = hit;
  s.pos += hit[0].length;
  return true;
});
md.renderer.rules.citation = (ts, i) => {
  const [, id, page, name] = ts[i].meta;
  return `<a class="cite" href="recall://source/${id}?page=${page || 0}" title="定位来源">↩ ${escapeHTML(name)}</a>`;
};
function math(value, block) {
  try {
    if (value.length > 8192) throw Error("long");
    return katex.renderToString(value.trim(), {displayMode:block, throwOnError:true, trust:false, maxExpand:500, maxSize:20});
  } catch (_) {
    const mark = block ? "$$" : "$";
    return `<code>${mark}${escapeHTML(value)}${mark}</code>`;
  }
}
md.inline.ruler.before("escape", "tex", (s, silent) => {
  if (s.src[s.pos] !== "$") return false;
  const width = s.src[s.pos + 1] === "$" ? 2 : 1;
  const mark = "$".repeat(width), start = s.pos + width;
  let end = s.src.indexOf(mark, start);
  while (end >= 0 && s.src[end - 1] === "\\") end = s.src.indexOf(mark, end + width);
  if (end <= start || end + width > s.posMax) return false;
  const value = s.src.slice(start, end);
  if (width === 1 && value.includes("\n")) return false;
  if (!silent) {
    const token = s.push("tex", "", 0);
    token.content = value; token.block = width === 2;
  }
  s.pos = end + width;
  return true;
});
md.renderer.rules.tex = (ts, i) => math(ts[i].content, ts[i].block);
window.showNote = function(text) {
  const target = document.querySelector("#note");
  const top = window.scrollY;
  try { target.innerHTML = md.render(text); }
  catch (_) { target.textContent = text; }
  window.scrollTo(0, top);
};
