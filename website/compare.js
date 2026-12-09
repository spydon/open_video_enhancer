for (const compare of document.querySelectorAll('.compare')) {
  const range = compare.querySelector('.compare__range');
  range.addEventListener('input', () => {
    compare.style.setProperty('--split', `${range.value}%`);
  });
}
