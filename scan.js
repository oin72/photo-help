// Copy the one-line start command.
const $ = (id) => document.getElementById(id);

$('copycmd').addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText($('cmd').value);
    $('copied').hidden = false;
  } catch {
    $('cmd').select(); // fall back: they can press Ctrl+C themselves
    $('copied').textContent = 'Please press Ctrl and C together to copy the highlighted line.';
    $('copied').hidden = false;
  }
});
