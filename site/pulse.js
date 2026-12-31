(() => {
  // The version on offer. Change this one line when a release is out.
  const version = '2.5.1';
  const $ = (s, r = document) => [...r.querySelectorAll(s)], still = matchMedia('(prefers-reduced-motion: reduce)');
  const site = $('.site')[0], hero = $('.hero')[0], phoneLike = /iPhone|iPad|Android/.test(navigator.userAgent);

  // Films play while they are on screen. With less motion they wait for a click.
  const stopped = new WeakSet();
  const play = v => { v.preload = 'auto'; const p = v.play(); if (p) p.catch(() => {}); };
  const seen = new IntersectionObserver(list => list.forEach(({ target: v, isIntersecting }) => {
    v.dataset.seen = isIntersecting ? '1' : '';
    if (!isIntersecting) v.pause(); else if (!still.matches && !stopped.has(v)) play(v);
  }), { threshold: 0.25 });
  $('video.film').forEach(v => {
    if (still.matches && v.dataset.still) v.poster = v.dataset.still;
    const b = document.createElement('button'); b.type = 'button'; b.className = 'pause';
    const say = () => { b.textContent = v.paused ? 'Play' : 'Pause'; b.classList.toggle('on', v.paused); };
    b.onclick = () => { if (v.paused) { stopped.delete(v); play(v); } else { stopped.add(v); v.pause(); } };
    v.addEventListener('play', say); v.addEventListener('pause', say); say();
    // A film that cannot load leaves its picture in place.
    v.addEventListener('error', () => { b.hidden = true; }); v.addEventListener('loadeddata', () => { b.hidden = false; });
    v.parentElement.append(b); seen.observe(v);
  });

  // A narrow page gets close-up films. Pictures do the same by themselves.
  const narrow = matchMedia('(max-width: 820px)');
  const fit = () => $('video[data-phone]').forEach(v => {
    v.dataset.wide ??= v.getAttribute('src'); v.dataset.widePoster ??= v.getAttribute('poster');
    const src = narrow.matches ? v.dataset.phone : v.dataset.wide; if (v.getAttribute('src') === src) return;
    v.poster = narrow.matches ? v.dataset.phonePoster : v.dataset.widePoster; v.src = src; if (v.dataset.seen && !still.matches && !stopped.has(v)) play(v);
  });
  fit(); narrow.addEventListener('change', fit);

  // The line under the headline follows the film.
  const dot = document.getElementById('nowdot'), time = document.getElementById('nowtime'), text = document.getElementById('nowtext');
  const steps = [[0, '9:00 AM', 'Nothing to see.', 'green'], [1.3, 'All morning', 'Nothing to see.', 'green'], [6.6, '2:12 PM', 'An AI is sending a lot of data to a new address.', 'amber'], [9.3, '2:12 PM', 'One click tells you what it is.', 'amber'], [13.7, '2:13 PM', 'Sorted. Back to work.', 'green'], [15, 'All afternoon', 'Nothing to see.', 'green'], [17, '9:00 PM', 'Nothing else today.', 'green'], [20.5, '9:00 AM', 'Nothing to see.', 'green']];
  let shown = 0;
  $('.hero video').forEach(v => v.addEventListener('timeupdate', () => {
    if (!v.offsetParent) return;
    let i = 0; steps.forEach((s, n) => { if (v.currentTime >= s[0]) i = n; });
    if (i === shown) return; shown = i; const [, t, words, tone] = steps[i];
    time.textContent = t; text.textContent = words; dot.className = 'dot ' + tone;
  }));

  // Past the first screen, the bar shows its own dot and the real time.
  if (hero) new IntersectionObserver(([e]) => site.classList.toggle('stuck', !e.isIntersecting), { rootMargin: '-60px 0px 0px 0px' }).observe(hero);
  const clock = document.getElementById('clock'), tick = () => { clock.textContent = new Date().toLocaleString('en-US', { weekday: 'short', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' }).replace(/,/g, '').replace(' at ', ' '); };
  tick(); setInterval(tick, 10000);

  // Tabs
  const tabs = $('[role=tab]');
  const choose = t => { tabs.forEach(o => { const on = o === t; o.setAttribute('aria-selected', on); o.tabIndex = on ? 0 : -1; document.getElementById(o.getAttribute('aria-controls')).hidden = !on; }); };
  tabs.forEach((t, i) => {
    t.onclick = () => choose(t);
    t.onkeydown = e => { const d = { ArrowRight: 1, ArrowLeft: -1 }[e.key]; if (!d) return; e.preventDefault(); const n = tabs[(i + d + tabs.length) % tabs.length]; choose(n); n.focus(); };
  });

  // The buttons fetch the app itself. On a phone it cannot be installed, so they send the page along instead.
  $('a.dl').forEach(a => {
    a.href = `https://github.com/NativeMojo/mojo-pulse/releases/download/v${version}/MojoPulse-${version}.dmg`;
    if (!phoneLike) return;
    a.textContent = a.dataset.phone; a.href = 'https://mojopulse.io/';
    if (navigator.share) a.addEventListener('click', e => { e.preventDefault(); navigator.share({ title: 'Mojo Pulse', url: 'https://mojopulse.io/' }).catch(() => {}); });
  });

  document.getElementById('copy').onclick = async e => {
    try { await navigator.clipboard.writeText('brew install --cask nativemojo/tap/mojo-pulse'); e.target.textContent = 'Copied'; } catch { e.target.textContent = 'Select it to copy'; }
    setTimeout(() => { e.target.textContent = 'Copy'; }, 1800);
  };
})();
