import {
  h,
  $,
  mount,
  icon,
  btn,
  fragment,
  field,
  select,
  submit,
  stamp,
  byID,
  short,
  area,
  checkbox,
} from './ui.js';

export async function continuityData(request, me, previous) {
  if (!me.owner) return {};
  try {
    const [node, edits] = await Promise.all([
      previous?.node ||
        request('exchange')
          .then((r) => r.json())
          .then((x) => x.node),
      request('conflicts').then((r) => r.json()),
    ]);
    return { node, edits };
  } catch (e) {
    return { syncError: e.message };
  }
}
export function conflicts(s, onlyJob) {
  const entries = Object.entries(s.edits || {}).filter(([id]) => !onlyJob || onlyJob === id);
  if (!entries.length) return null;
  return h`<section class="conflict-list"><h2>Changes to reconcile</h2><div class="decision-rows">${entries.map(
    ([id, c]) => h`<button class="decision-row" data-action="conflict" data-id="${id}">
    ${icon('branch')}<span><b>${c.current.title}</b><small>Both hosts edited this assignment. Compare revisions before resuming.</small></span>${icon('right', 16)}</button>`,
  )}</div></section>`;
}
export function executionDetails(s, j) {
  if (!s.node || !j.home) return null;
  return h`<div class="prompt-box"><p>${j.home === s.node ? 'This office owns execution.' : 'A paired office owns execution. You can propose a revised brief here before reconciling.'}</p>
    <small class="mono">${j.home}</small>
    ${j.transferTo && h`<p class="alert">Transfer pending. Run a two-way sync. Destination <code>${j.transferTo}</code></p>`}
    <div class="actions">${j.home === s.node && j.room !== 'desk' && !s.edits?.[j.id] && btn('transfer', j.transferTo ? 'Cancel offer' : 'Transfer execution', 'swap', j.id)}
    ${j.room !== 'desk' && btn('syncGuide', 'Sync room', 'refresh', j.room)}
    ${s.edits?.[j.id] && btn('conflict', 'Review conflict', 'branch', j.id, 'solid')}</div>
  </div>`;
}
export function continuity(s) {
  if (!s.me.owner) return null;
  return h`<section class="stack"><h2>Continue on another host</h2>
    ${
      s.syncError
        ? h`<p class="alert">Office identity unavailable. ${s.syncError}</p>`
        : h`
      <p>Pair a device for shared control. To move execution, connect a second office and transfer the assignment to its node ID. Only one host runs it at a time.</p>
      <div class="prompt-box"><h3>This office’s node ID</h3>
        <p class="mono">${s.node}</p>
        <div class="actions">${btn('copyNode', 'Copy ID', 'copy')}${btn('syncGuide', 'Connect offices', 'refresh', '', 'solid')}</div>
      </div>
      ${conflicts(s) || h`<p class="note">${icon('check', 16)} No conflicting revisions on this host.</p>`}
      <h3>Execution owners</h3>
      <div class="rows">${s.jobs
        .filter((j) => j.room !== 'desk')
        .map(
          (j) => h`<div class="list-item">
       <div><a class="link" href="${fragment('job', j.id)}">${short(j.title, 80)}</a><p>${j.home === s.node ? 'This office' : 'Other host'} · ${j.status}</p></div>
       ${s.edits?.[j.id] ? btn('conflict', 'Review', 'branch', j.id) : j.home === s.node ? btn('transfer', j.transferTo ? 'Cancel offer' : 'Transfer', 'swap', j.id) : btn('syncGuide', 'Sync room', 'refresh', j.room)}
      </div>`,
        )}</div>`
    }
  </section>`;
}
function revisionCard(label, j) {
  return h`<div class="revision"><h3>${label}</h3>
   <small>${stamp(j.updated)} · Revision ${j.revision} · ${j.status}</small>
   <p class="prose">${j.brief}</p>
   <p class="note">${j.progress}% · ${j.model}</p>
   <details><summary>Result and files</summary><p class="prose">${j.result || 'No recorded result.'}</p>
   ${j.artifacts?.map((a) => h`<p>${a.name}</p><code>${a.sha256}</code>`)}</details>
  </div>`;
}
export function compareRevisions(s, id) {
  const c = s.edits?.[id];
  if (!c) throw new Error('This conflict is no longer pending.');
  return h`<div class="stack"><p>Compare the changed brief, outcome and files. Execution stays with its current host.</p>
    <div class="cols">${revisionCard('Current', c.current)}${revisionCard('Incoming', c.incoming)}</div>
    <a class="link" href="${fragment('job', id, { view: 'time' })}">Inspect event history ${icon('upRight', 14)}</a>
    ${
      c.current.home !== c.incoming.home
        ? h`<p class="alert">The execution owners disagree. Verify the transfer on the original host before reconciling.</p>`
        : c.current.home !== s.node
          ? h`<p>Resolve this conflict on its execution host.</p><code>${c.current.home}</code>`
          : h`<form data-form="resolve" class="stack" data-id="${id}">
     <label class="field"><span>Revision to keep</span><select name="target" required><option value="">Choose after comparison</option><option value="current">Current</option><option value="incoming">Incoming</option></select></label>
     ${area('text', 'Reason for choosing this revision', '', 'Add a note to the ledger.', 3, false)}
     ${submit('Review choice', 'check')}</form>`
    }
  </div>`;
}
export function transfer(s, j, peer) {
  if(j.transferTo) return h`<form data-form="transfer" data-id="${j.id}" data-version="${j.revision}" class="stack">
    <p>Cancel the offer for <b>${j.title}</b>? This office retains execution until it receives a matching checkpoint from the destination.</p>
    <input type="hidden" name="target" value="cancel">
    ${submit('Cancel pending offer', 'swap')}</form>`;
  if(!peer) return h`<div class="stack"><p>Run a two-way sync first so that both offices can confirm each other’s node ID.</p>${btn('syncGuide','Connect offices','refresh',j.room)}</div>`;
  return h`<form data-form="transfer" data-id="${j.id}" data-version="${j.revision}" class="stack">
    <p>Pause <b>${j.title}</b> at the current checkpoint. The paired office must confirm receipt before execution changes hands.</p>
    <p class="mono">Destination <br><b>${peer}</b></p>
    <input name="target" type="hidden" value="${peer}">
    <p>Complete a two-way sync, verify the work, then resume on the destination. You can cancel here until the checkpoint is confirmed.</p>
    ${submit('Request transfer', 'swap')}</form>`;
}
export function syncGuide(s, id) {
  const rooms = s.rooms.filter((r) => r.id !== 'desk');
  if (!rooms.length)
    return h`<p>Create a project room first. Your personal desk cannot be synchronized.</p>${btn('createRoom', 'New room', 'plus')}`;
  return h`<div class="stack">
   <p>Run these steps from the office host. The peer must be your own trusted office. Verify its HTTPS address and node ID on the other machine.</p>
   <form id="sync-form" class="stack">
     ${select('room', 'Project room', rooms, id || rooms[0]?.id, 'Room history, assignments and files are synchronized together. Device access stays local.')}
     ${field('peer', 'Verified peer origin', '', { placeholder: 'https://office.example.org', type: 'url', required: true })}
     ${field('node', 'Confirm peer node ID', '', { hint: 'Optional for first sync. Subsequent syncs require the same peer.', required:false })}
     ${select(
       'direction',
       'Direction',
       [
         ['both', 'Reconcile both directions'],
         ['push', 'Send to peer'],
         ['pull', 'Receive from peer'],
       ],
       'both',
     )}
     ${checkbox('follow', 'Keep checking after reconnect until stopped')}
     ${submit('Prepare command', 'code')}
   </form><div id="sync-command"></div>
   <div class="note">${icon('shield', 17)} Do not paste tokens into a URL or a command. Remote execution needs explicit transfer under Run actions. Use both directions to confirm a handoff.</div>
   <a class="link" href="#settings=devices">Review execution owners and conflicts ${icon('right', 14)}</a>
  </div>`;
}
export function syncCommand(s, form) {
  const f = new FormData(form),
    room = f.get('room');
  const url = new URL(f.get('peer'));
  const loopback = ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname);
  if (
    (url.protocol !== 'https:' && !(loopback && url.protocol === 'http:')) ||
    url.username ||
    url.password ||
    url.search ||
    url.hash ||
    url.pathname !== '/' ||
    url.origin === location.origin ||
    !/^[a-z0-9.:/[\]-]+$/i.test(url.origin)
  ) {
    throw new Error('Enter a different trusted HTTPS origin with no path or credentials.');
  }
  if (
    !byID(s.rooms, room) ||
    room === 'desk' ||
    !/^(\w[\w.-]*)$/.test(room) ||
    !['push', 'pull', 'both'].includes(f.get('direction'))
  )
    throw new Error('Choose an eligible project room.');
  if (!/^[a-z0-9.:/[\]-]+$/i.test(location.origin)) throw new Error('Use a trusted office origin.');
  const node=String(f.get('node')||'').trim();
  if(node&&!/^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,95}$/.test(node))throw Error('Check the peer node ID.');
  return `agency studio --url '${location.origin}' sync '${room}' --peer '${url.origin}' --direction ${f.get('direction')}${node?" --expect-node '"+node+"'":''}${f.has('follow') ? ' --follow' : ''}`;
}
export function prepareSync(s, root) {
  const form = $('#sync-form', root);
  if (!form) return;
  const out = $('#sync-command', root);
  form.oninput = () => out.replaceChildren();
  form.onsubmit = (e) => {
    e.preventDefault();
    try {
      const command = syncCommand(s, form);
      mount(
        out,
        h`<div class="prompt-box"><p>Set <code>AGENCY_PEER_TOKEN</code> privately in the terminal environment. Set <code>AGENCY_STUDIO_TOKEN</code> if this terminal does not use the local owner's office. The sync command needs owner authorization on both hosts.</p>
        <pre class="document" tabindex="0">${command}</pre>
        ${btn('copyCommand', 'Copy command', 'copy')}
      </div>`,
      );
      const copy = $('[data-action=copyCommand]', out);
      copy.onclick = async () => {
        try {
          await navigator.clipboard.writeText(command);
          copy.textContent = 'Copied';
        } catch {
          copy.textContent = 'Select and copy the command above';
        }
      };
    } catch (err) {
      mount(out, h`<p class="alert" role="alert">${err.message}</p>`);
    }
  };
}
