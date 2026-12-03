/* CASSIE site behaviour: hover tooltips for heatmap cells, opening a transcript tab from a
   link (#noscaffold, #basic, #advanced, #mcp, #rag), and the side-by-side comparison view. */
(function () {
  'use strict';

  function el(tag, attrs, children) {
    var n = document.createElement(tag);
    Object.keys(attrs || {}).forEach(function (k) {
      if (k === 'text') n.textContent = attrs[k];
      else if (k === 'class') n.className = attrs[k];
      else n.setAttribute(k, attrs[k]);
    });
    (children || []).forEach(function (c) { if (c) n.appendChild(c); });
    return n;
  }

  /* ---------- tooltip for [data-tip] ---------- */
  var tip = null;
  function place(e) {
    if (!tip) return;
    var x = e.clientX + 14, y = e.clientY + 14;
    var r = tip.getBoundingClientRect();
    if (x + r.width > window.innerWidth - 8) x = e.clientX - r.width - 14;
    if (y + r.height > window.innerHeight - 8) y = e.clientY - r.height - 14;
    tip.style.left = x + 'px';
    tip.style.top = y + 'px';
  }
  document.addEventListener('mouseover', function (e) {
    var t = e.target.closest && e.target.closest('[data-tip]');
    if (!t) return;
    if (!tip) { tip = el('div', { class: 'cassie-tip', role: 'tooltip' }); document.body.appendChild(tip); }
    tip.textContent = t.getAttribute('data-tip');
    tip.classList.add('is-on');
    place(e);
  });
  document.addEventListener('mousemove', function (e) {
    if (tip && tip.classList.contains('is-on')) place(e);
  });
  document.addEventListener('mouseout', function (e) {
    var t = e.target.closest && e.target.closest('[data-tip]');
    if (t && tip && !(e.relatedTarget && t.contains(e.relatedTarget))) tip.classList.remove('is-on');
  });

  /* ---------- open the transcript tab named in the URL hash ---------- */
  function openTabFromHash() {
    var id = decodeURIComponent(location.hash.slice(1));
    if (!id) return;
    var block = document.getElementById(id);
    if (!block || !block.classList.contains('tabbed-block')) return;
    var set = block.closest('.tabbed-set');
    var idx = Array.prototype.indexOf.call(block.parentNode.children, block);
    var inputs = set.querySelectorAll(':scope > input');
    if (inputs[idx]) {
      inputs[idx].checked = true;
      inputs[idx].dispatchEvent(new Event('change', { bubbles: true }));
      set.scrollIntoView({ block: 'start' });
    }
  }
  window.addEventListener('hashchange', openTabFromHash);
  window.addEventListener('load', function () { setTimeout(openTabFromHash, 60); });

  /* ---------- compare view ---------- */
  var root = document.getElementById('cassie-compare');
  if (!root) return;

  fetch(root.getAttribute('data-src'))
    .then(function (r) { return r.json(); })
    .then(init)
    .catch(function () {
      root.textContent = 'The comparison data could not be loaded. Each vignette page shows all five transcripts in tabs.';
    });

  function init(d) {
    var q = new URLSearchParams(location.search);
    var codes = d.configs.map(function (c) { return c.code; });
    var byCode = {};
    d.configs.forEach(function (c) { byCode[c.code] = c; });
    var ids = d.vignettes.map(function (v) { return v.id; });
    var state = {
      v: ids.indexOf(q.get('v')) >= 0 ? q.get('v') : ids[0],
      a: codes.indexOf(q.get('a')) >= 0 ? q.get('a') : codes[0],
      b: codes.indexOf(q.get('b')) >= 0 ? q.get('b') : null
    };
    if (!state.b || state.b === state.a) state.b = state.a === codes[codes.length - 1] ? codes[codes.length - 2] : codes[codes.length - 1];

    function select(label, options, value, onChange) {
      var s = el('select', { 'aria-label': label });
      options.forEach(function (o) {
        if (o.group) {
          var g = el('optgroup', { label: o.group });
          o.items.forEach(function (i) { g.appendChild(el('option', { value: i.value, text: i.label })); });
          s.appendChild(g);
        } else {
          s.appendChild(el('option', { value: o.value, text: o.label }));
        }
      });
      s.value = value;
      s.addEventListener('change', function () { onChange(s.value); });
      return el('label', {}, [document.createTextNode(label), s]);
    }

    var vOpts = ['Diagnostic', 'Treatment'].map(function (task) {
      return {
        group: task,
        items: d.vignettes.filter(function (v) { return v.task === task; }).map(function (v) {
          return { value: v.id, label: v.title + (v.red ? ' (red flag)' : '') };
        })
      };
    });
    var cOpts = d.configs.map(function (c) { return { value: c.code, label: c.name }; });

    var controls = el('div', { class: 'cassie-cmp__controls' });
    var out = el('div', {});
    root.textContent = '';
    root.appendChild(controls);
    root.appendChild(out);

    function drawControls() {
      controls.textContent = '';
      controls.appendChild(select('Vignette', vOpts, state.v, function (x) { state.v = x; render(); }));
      controls.appendChild(select('Left', cOpts, state.a, function (x) { state.a = x; render(); }));
      controls.appendChild(select('Right', cOpts, state.b, function (x) { state.b = x; render(); }));
      var swap = el('button', { class: 'cassie-cmp__swap', type: 'button', text: 'Swap sides' });
      swap.addEventListener('click', function () { var t = state.a; state.a = state.b; state.b = t; drawControls(); render(); });
      controls.appendChild(swap);
    }

    function answerCell(x, i) {
      var cell = el('div', { class: 'cassie-cmp__cell' });
      if (!x) { cell.appendChild(el('p', { class: 'cassie-muted', text: 'No turn.' })); return cell; }
      var turn = el('div', { class: 'cassie-turn cassie-turn--agent' });
      if (i > 0 && x.q) turn.appendChild(el('p', { class: 'cassie-cmp__said', text: 'Clinician said: “' + x.q + '”' }));
      turn.appendChild(el('div', { class: 'cassie-turn__who', text: x.who || 'Agent' }));
      var body = el('div', { class: 'cassie-turn__body' });
      x.a.forEach(function (p) { body.appendChild(el('p', { text: p })); });
      turn.appendChild(body);
      cell.appendChild(turn);
      return cell;
    }

    function render() {
      var v = d.vignettes[ids.indexOf(state.v)];
      var A = d.t[state.v][state.a], B = d.t[state.v][state.b];
      var seq = d.sequences[v.task] || [];
      out.textContent = '';
      var link = el('a', { href: root.getAttribute('data-vignettes') + v.id + '/', text: 'Open the vignette page' });
      out.appendChild(el('blockquote', { class: 'cassie-cmp__vignette' }, [
        el('strong', { text: v.title + ' (' + v.task + ')' + (v.red ? ', red-flag scenario' : '') + '. ' }),
        document.createTextNode(v.text + ' '), link]));

      var grid = el('div', { class: 'cassie-cmp__grid' });
      [[state.a, A], [state.b, B]].forEach(function (p) {
        grid.appendChild(el('div', { class: 'cassie-cmp__head' }, [
          document.createTextNode(byCode[p[0]].name),
          el('span', { text: 'Composite ' + p[1].composite.toFixed(1) + ' · raw ' + p[1].raw + '/28' })]));
      });
      var n = Math.max(A.x.length, B.x.length);
      for (var i = 0; i < n; i++) {
        var std = seq[i] ? seq[i].replace(/\[vignette\]\.?/, '(the vignette).') : '';
        grid.appendChild(el('div', { class: 'cassie-cmp__q' }, [
          document.createTextNode('Question ' + (i + 1)), std ? el('span', { text: std }) : null]));
        grid.appendChild(answerCell(A.x[i], i));
        grid.appendChild(answerCell(B.x[i], i));
      }
      out.appendChild(grid);
      history.replaceState(null, '', '?v=' + state.v + '&a=' + state.a + '&b=' + state.b);
    }

    drawControls();
    render();
  }
})();
