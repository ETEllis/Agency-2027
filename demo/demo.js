const movie=document.getElementById('desk');
for(const button of document.querySelectorAll('button[data-at]'))button.onclick=()=>{movie.currentTime=Number(button.dataset.at);movie.play().catch(()=>movie.focus())}
