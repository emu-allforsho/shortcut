(function () {
  // ---------- iPhone / Android の切り替え ----------
  const seg = document.querySelector('.seg');
  const tabs = [...document.querySelectorAll('.tab')];

  function show(id) {
    tabs.forEach(t => {
      const panelId = t.getAttribute('aria-controls');
      const on = panelId === id;
      t.setAttribute('aria-selected', on);
      document.getElementById(panelId).hidden = !on;
    });
    seg.dataset.active = id;                         // 白い枠を左右に動かす
    try { localStorage.setItem('os-tab', id); } catch (e) {}  // 次に開いたとき同じタブにする
  }
  tabs.forEach(t => t.addEventListener('click', () => show(t.getAttribute('aria-controls'))));

  // ---------- カードの開閉 ----------
  function setOpen(card, open) {
    const head = card.querySelector('.card-head');
    const body = card.querySelector('.card-body');
    if (open) card.dataset.open = ''; else delete card.dataset.open;
    head.setAttribute('aria-expanded', open);
    body.inert = !open;                              // 閉じている中身にはタブ移動しない
  }
  document.querySelectorAll('.card').forEach(card => {
    const head = card.querySelector('.card-head');
    const body = card.querySelector('.card-body');
    body.id = card.id + '-body';
    head.setAttribute('aria-controls', body.id);
    setOpen(card, card.hasAttribute('data-open'));
    head.addEventListener('click', () => setOpen(card, !card.hasAttribute('data-open')));
  });

  // ---------- ページ内リンク（#〜）で移動する ----------
  // 必要ならタブを切り替え、カードなら開いてからスクロールする
  function go(id) {
    const el = document.getElementById(id);
    if (!el) return;
    const panel = el.closest('[role=tabpanel]');
    if (panel && panel.hidden) show(panel.id);
    if (el.classList.contains('card')) setOpen(el, true);
    requestAnimationFrame(() => el.scrollIntoView({ block: 'start' }));
    // 更新しても同じカードが開き続けないよう、URL の #〜 は消しておく
    try { history.replaceState(null, '', location.pathname + location.search); } catch (e) {}
  }

  // ---------- 上部に固定されたときに下線を出す ----------
  const toolbar = document.getElementById('toolbar');
  new IntersectionObserver(
    ([e]) => toolbar.classList.toggle('stuck', e.intersectionRatio < 1),
    { threshold: [1], rootMargin: '-1px 0px 0px 0px' }
  ).observe(toolbar);

  // ---------- お知らせ（トースト） ----------
  const toast = document.getElementById('toast');
  const toastMsg = document.getElementById('toast-msg');
  let toastTimer;
  function notify(text) {
    toastMsg.textContent = text;
    toast.classList.add('show');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => toast.classList.remove('show'), 1800);
  }

  // ---------- コマンドのコピーボタン ----------
  document.querySelectorAll('.code').forEach(box => {
    const pre = box.querySelector('pre');
    const btn = document.createElement('button');
    btn.className = 'copy';
    btn.type = 'button';
    btn.setAttribute('aria-label', 'コピー');
    btn.innerHTML = '<svg class="i cp"><use href="#i-copy"/></svg><svg class="i ok"><use href="#i-check"/></svg>';
    box.appendChild(btn);

    btn.addEventListener('click', () => {
      const done = () => {
        btn.classList.add('done');
        notify('コピーしました');
        setTimeout(() => btn.classList.remove('done'), 1600);
      };
      // コピーできないブラウザでは、文字を選択した状態にして長押しでコピーしてもらう
      const fallback = () => {
        const r = document.createRange();
        r.selectNodeContents(pre);
        const sel = getSelection();
        sel.removeAllRanges();
        sel.addRange(r);
        notify('選択しました。長押しでコピーしてください');
      };
      try { navigator.clipboard.writeText(pre.innerText).then(done, fallback); } catch (e) { fallback(); }
    });
  });

  // ---------- 最初に開いたとき ----------
  let saved = null;
  try { saved = localStorage.getItem('os-tab'); } catch (e) {}
  if (saved && document.getElementById(saved)) show(saved);
  if (location.hash) go(location.hash.slice(1));
  window.addEventListener('hashchange', () => { if (location.hash) go(location.hash.slice(1)); });
})();
