const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');

for (const compare of document.querySelectorAll('.compare')) {
  const range = compare.querySelector('.compare__range');
  const clip = compare.classList.contains('compare--clip') ? setUpClip(compare, range) : null;
  range.addEventListener('input', () => {
    compare.style.setProperty('--split', `${range.value}%`);
    clip?.draw();
  });
}

function setUpClip(compare, range) {
  const video = compare.querySelector('.clip__video');
  const canvas = compare.querySelector('.clip__canvas');
  const context = canvas.getContext('2d');
  const toggle = compare.closest('.clip').querySelector('.clip__toggle');
  let pausedByVisitor = reducedMotion.matches;
  let visible = false;

  const draw = () => {
    if (video.readyState < HTMLMediaElement.HAVE_CURRENT_DATA) return;
    const { width, height } = canvas;
    const split = Math.round((width * range.value) / 100);
    if (split > 0) context.drawImage(video, 0, 0, split, height, 0, 0, split, height);
    if (split < width) {
      context.drawImage(video, split, height, width - split, height, split, 0, width - split, height);
    }
  };

  const drawEveryFrame = () => {
    draw();
    if (video.paused) return;
    if ('requestVideoFrameCallback' in video) {
      video.requestVideoFrameCallback(drawEveryFrame);
    } else {
      requestAnimationFrame(drawEveryFrame);
    }
  };

  const update = () => {
    toggle.textContent = pausedByVisitor ? 'Play' : 'Pause';
    if (visible && !pausedByVisitor) {
      video.play().catch(() => {});
    } else {
      video.pause();
    }
  };

  video.addEventListener('loadeddata', () => {
    draw();
    compare.classList.add('is-ready');
  });
  video.addEventListener('play', drawEveryFrame);
  video.addEventListener('seeked', draw);

  toggle.addEventListener('click', () => {
    pausedByVisitor = !pausedByVisitor;
    update();
  });
  toggle.hidden = false;

  new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting;
    if (visible && video.preload === 'none') {
      video.preload = 'auto';
      video.load();
    }
    update();
  }, { rootMargin: '200px' }).observe(compare);

  update();
  return { draw };
}
