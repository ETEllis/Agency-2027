const movie=document.getElementById('desk');
for(const button of document.querySelectorAll('button[data-at]'))button.onclick=()=>{movie.currentTime=Number(button.dataset.at);movie.play().catch(()=>movie.focus())}

// Keep chapter jumps and the scenery reel from playing over one another.
const clips = document.querySelectorAll('video');
for (const clip of clips) clip.addEventListener('play', () => {
  for (const other of clips) if (other !== clip) other.pause();
});
