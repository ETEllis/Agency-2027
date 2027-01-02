import { h, mount, byID, btn, fragment, short, count, icon, errorHTML } from './ui.js';
export async function patterns(el, s, request) {
  if (!el || !s.me.owner) return;
  try {
    const result = await (await request('patterns')).json();
    if (!el.isConnected || !Array.isArray(result) || !result.length) return;
    mount(
      el,
      h`<section class="stack">
       <h2>Teams worth keeping</h2>
       ${result.map(
         (p) => h`<article class="prompt-box">
         <div class="between"><h3>${p.name}</h3><small>${count(p.runs.length, 'run')}</small></div>
         <p>${p.summary}</p>
         <details class="advanced"><summary>Inspect supporting runs</summary>
          <div class="stack">
           <div class="tags">${p.actors.map((id) => h`<span>${byID(s.agents, id)?.name || id}</span>`)}</div>
           ${p.runs.map((id) => h`<a class="link" href="${fragment('job', id, { view: 'time' })}">${short(byID(s.jobs, id)?.title || id, 80)} ${icon('timeline', 15)}</a>`)}
          </div>
         </details>
         ${btn('saveTeam', 'Save with fresh permissions', 'team', p.job, 'solid')}
       </article>`,
       )}
    </section>`,
    );
  } catch (e) {
    if (el.isConnected) mount(el, errorHTML(e.message));
  }
}
