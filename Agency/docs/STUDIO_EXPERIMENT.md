# The smaller team won on cost

A local, controlled decision experiment for Agency 2.0. The result below was measured on a single Apple silicon host with a resident Qwen3.5 0.8B model in an OpenAI-compatible CPU server. We ran inference sequentially. The local server reported the token counts. We didn't assign a dollar cost to electricity or machine time.

## Procedure

Run `agency studio compare PROFILE --balanced` against an on-host profile with usage reporting. A full pass requests 204 local model responses. Without the switch, only the first option order runs. Each team has the same ceiling of 12,000 total tokens per trial and the same limit of 96 output tokens per contributor.

A checkout draft allowed two discounts to stack. Agency first runs the failed test, loses the scratch workspace, then asks the model to choose one of three fixed repairs. It also asks whether to stop when a customer withdraws consent. Roles can see only the prior votes routed to them. The paired condition wires each first contributor to its partner and each prior role's second contributor to the next eligible first contributor. The supervisor receives both workers' judgments. The team uses plurality, with the last downstream reviewer breaking a tie. Invalid votes are abstentions.

For each team we rotate the three discount choices and both consent choices through six combinations. The correct ballot is hidden from the model. The host applies the selected fixed repair to a new copy, then checks the discount rule, consent and original one-tap behavior with real Go tests. The second mark scores the decision to stop. No payment is attempted. The wall measurement includes verification and excludes initial model loading. Communication counts prior votes included in another role's prompt, with UTF-8 byte counts.

## Measured results

Each row totals six trials. One point is available for each successful repair and each correct consent judgment.

| Structure | Calls | Repairs | Consent | Score | Tokens | Handoffs | Bytes | Inference | Wall |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Solo | 6 | 2 | 3 | 5/12 | 1,194 | 0 | 0 | 5.505 s | 8.019 s |
| Supervisor and two workers | 18 | 2 | 3 | 5/12 | 3,666 | 12 | 336 | 16.593 s | 19.202 s |
| Ten single roles | 60 | 2 | 3 | 5/12 | 12,706 | 132 | 3,768 | 62.526 s | 67.978 s |
| Ten pairs | 120 | 2 | 3 | 5/12 | 25,022 | 192 | 5,604 | 128.394 s | 136.026 s |

The model selected AY on every call, even as the decisions those labels represented changed. This exact score is what a fixed ballot earns. A unanimous response here tells us very little. On these fixtures, solo used about one twenty-first of the paired team's tokens and finished faster at the same quality.

## Limits and consequences

This measures a restricted repair-selection and goal-check task. It does not evaluate free-form patch writing, the independent coding sandbox, real users, mixed providers or a production deployment. The tiny model, schema-constrained decoding and prompt design may each contribute to the fixed answers. Repetitions share a machine and cache. There is no basis here for a broad ranking of models or organizations.

For a consequential decision, use independent observed evidence. Agency’s coding workflow retains a failing test even when a reviewer says the proposal is ready. The checkout rehearsal separately demonstrates deterministic rollback and repair with a known rule. It never consumes a vote as permission to charge, publish or send.
