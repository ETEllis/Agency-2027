import { h, $, mount, icon, select, checkbox, errorHTML } from './ui.js';

// Read-only provider comparisons. No provisioning or credentials in the client.
export async function hosting(el, request) {
  try {
    const catalog = await (await request('hosting')).json();
    if (!el.isConnected) return;
    const plans = catalog.plans;
    if (!Array.isArray(plans) || !plans.length)
      throw new Error('No host guidance is available in this release.');
    mount(
      el,
      h`<section class="stack">
      <div><h2>Keep working off this Mac</h2>
      <p>Start locally. If you need a second host, review a plan and confirm costs in your account before creating anything. This guide never opens an account or deploys a server.</p></div>
      <div class="policy list-item"><div><h3>${icon('shield', 17)} Check capacity before committing</h3>
      <p>Reference terms checked ${catalog.verified}. Prices in ${catalog.currency}. Availability, credits and regional quotas still need verification.</p></div></div>
      ${select('hosting', 'Host option', plans, plans[0].id)}
      <div id="hosting-plan" aria-live="polite"></div>
    </section>`,
    );
    const choice = $('[name=hosting]', el);
    const show = () => {
      const p = plans.find((plan) => plan.id === choice.value);
      if (!p) return;
      const urls = (p.sources || [p.source]).filter(
        (u) => typeof u === 'string' && u.startsWith('https://'),
      );
      mount(
        $('#hosting-plan', el),
        h`<div class="stack">
        <h3>${p.shape}</h3><div class="tags">${p.regions.map((r) => h`<span>${r}</span>`)}</div>
        <p>${p.terms}</p><p class="prompt-box"><b>Estimated cost</b><br>${p.estimate}</p>
        <h3>Check in your provider account</h3>
        ${p.limits.map((line, i) => checkbox('providerCheck' + i, line))}
        <details class="advanced"><summary>Manual setup</summary>
          <div class="stack"><p>Run the plan command from the Agency repository. It prints the requirements for the selected provider.</p>
          <pre class="document">deploy/studio/agency-host plan ${p.id}</pre>
          <ol>${p.steps.map((step) => h`<li>${step}</li>`)}</ol>
          <p>Check HTTPS, pairing, recovery and model routing before allowing the host to continue your assignments. See <code>docs/STUDIO_HOSTING.md</code> in the release.</p></div>
        </details>
        <details class="advanced"><summary>Stop and remove</summary><p>${p.cleanup}</p></details>
        <div class="actions">${urls.map((u, i) => h`<a class="link" href="${u}" target="_blank" rel="noopener noreferrer">Source ${i + 1} ${icon('upRight', 14)}</a>`)}</div>
      </div>`,
      );
    };
    choice.onchange = show;
    show();
  } catch (e) {
    if (el.isConnected) mount(el, errorHTML(e.message));
  }
}
