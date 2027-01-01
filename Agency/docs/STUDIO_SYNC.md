# Keep a project working across two offices

Studio can reconcile one project room between two separately running hosts. A useful example is a local Mac and a Linux VPS. A paired phone controls a host through its own session. The phone does not run the reconciliation process.

## Prepare both hosts

1. Start one office per host, each with a different private data directory and node ID. Do not clone a running office database onto another server. Configure a real local profile on each side before handing off model-backed work.
2. Put the remote host behind a trusted HTTPS origin. Plain HTTP is accepted only on loopback. See [hosting](STUDIO_HOSTING.md) for deployment preparation. The CLI relies on a trusted TLS certificate, independently of the desktop clients’ optional certificate pin.
3. Read `agency studio identity` on each machine, or open **Settings → Devices**. Verify both node IDs with the person who controls the other host. The ID identifies the machine. The bearer token authorizes the connection.
4. Create a project room. Studio refuses to replicate the personal desk. Review the contents and get permission to send them to the peer. This is a whole-room operation, including the room's messages, files, instructions and prior decisions. Inference policy does not authorize data transfer.
5. Use a dedicated, revocable owner device token on the receiving host. Supply it through `AGENCY_PEER_TOKEN` using your credential manager. Supply `AGENCY_STUDIO_TOKEN` when controlling a nonlocal source or a different office. Avoid putting either token in a URL or shell history.

## Connect

Run the command below from the source host. Replace the three arguments with verified values. The first exchange pins one peer ID per project on the receiving side. A successful two-way exchange binds both offices. Each subsequent exchange checks the pinned identity before it transmits room data.

```sh
agency studio sync "$ROOM" --peer "$PEER_HTTPS_ORIGIN" --expect-node "$PEER_NODE_ID"
```

Use `--follow` for periodic reconnection while the process is running. It checks for changes every 30 seconds and stops on interruption or a peer identity mismatch. A failed network request leaves the source and destination ledgers in place. Running the same command again is safe. A one-way operation uses `--direction push` or `--direction pull`. Use both directions for initiating and confirming a transfer.

The two offices exchange a room snapshot through an authenticated owner endpoint. Only the assigned execution host can run that job. A disconnected peer can start separate jobs, add notes and propose a revised brief. Each job has a per-host version vector, so unrelated changes do not conflict. The recipient assigns its own local sequence numbers and retains event IDs, source timestamps and origin.

## Transfer execution

Use **Run actions → Transfer execution** or this CLI action on the current owner. The target must match the room's paired node. A one-way push alone does not finish the handoff.

```sh
jq -nc --arg job "$JOB" --arg target "$PEER_NODE_ID" \
  '{action:"transfer", job:$job, target:$target}' | agency studio action
agency studio sync "$ROOM" --peer "$PEER_HTTPS_ORIGIN" --expect-node "$PEER_NODE_ID"
```

1. The current owner pauses work and saves an offer with a unique identifier. The original host retains ownership while the offer is pending. Both hosts block execution and consequential actions for the pending job.
2. The destination stores the checkpoint. The next reverse exchange acknowledges that exact revision. The original owner commits the release only after matching the destination, offer, version, work, decisions and step references.
3. The destination receives the committed grant and can now act. A dropped final response leaves no active executor until sync returns. The source cannot grant itself the job back through a retry.
4. Inspect `agency studio state` on the recipient. Verify its node matches the job's `home` and `transferTo` is absent. Check the local model profile and any unresolved budget reservations. Resume an interrupted job manually. For an existing review request, resolve the waiting decision there.

```sh
jq -nc --arg job "$JOB" '{action:"resume", job:$job}' | agency studio action
```

Until the source commits a matching acknowledgment, it can withdraw its offer. Select **Cancel offer** or use the following action on the source. Synchronize again so the peer sees the withdrawal. Late receipts for the canceled offer cannot release the job.

```sh
jq -nc --arg job "$JOB" '{action:"transfer", job:$job, target:"cancel"}' | agency studio action
```

After a completed handoff, move the job back by initiating a new offer on its current execution owner.

## Resolve a conflict

Concurrent edits to the same job hold it for review on the execution host. An offline revision that races an offer withdraws the offer. The owner must compare the two versions, choose the brief to keep and synchronize again. The remaining jobs in the room continue reconciling.

```sh
agency studio conflicts
jq -nc --arg job "$JOB" --argjson version "$CURRENT_REVISION" \
  '{action:"resolve", job:$job, version:$version, target:"incoming", text:"Use the amended scope"}' \
  | agency studio action
```

Use `target:"current"` to retain the existing brief. Only the active owner can resolve a conflicting job. Incoming proposed edits supply a brief. They cannot replace the owner's access, budget or credentials. Earlier artifact evidence remains available.

## Boundaries and verification

- This protocol assumes two trusted owner-controlled installations. The optional first-use ID check complements HTTPS. A node ID is public identification, not a secret. Each project currently has one bound peer. A lost execution owner requires recovery of that host's state, not a unilateral takeover.
- Owner tokens, device memberships, personal model assignments, provider credentials, schedules, live MCP and plugin grants, contact identities, recording preferences and external delivery authority stay host-local. A transferred job uses the receiver's permissions. Guest-originated work retains local-inference restrictions. Owners should inspect the peer's configured profile IDs before resuming.
- A transfer does not move existing mail or phone delivery grants. A non-owning host cannot claim the original sender's identity. Keep uncertain provider receipts under manual review. Data that is already on a trusted replica is not erased by revoking a new connection.
- The snapshot includes artifact bytes encoded in JSON. Each transfer is currently limited to a 32 MiB HTTP body. Large asset libraries, streaming file transport and quorum-based disaster recovery are outside this version.
- Run `go test -count=1 -run 'TestSync|TestTwoOfficesAndConflict' ./internal/studio ./cmd` for protocol checks. After building the current binary, run `AGENCY_BIN=./agency scripts/studio-continuity` with Go, jq, curl and Python 3 installed. The script uses disposable loopback hosts, stops the source process, resumes the peer, checks reconnection and compares artifacts. Passing it only establishes the two-process scenario. It does not verify an actual VPS, network availability during sleep, or delivery through a live provider.
## Tested across operating systems

A separate Debian arm64 virtual machine ran the Linux host and its own Go toolchain. Its only interface was loopback. A host-only VirtIO socket transported the application protocol. A macOS office opened a fresh project. Both sides added a note while disconnected. A transfer to an untrusted node failed. A legitimate offer was canceled before a second offer was accepted.

After the Mac office process stopped, the Linux office resumed the checkout, ran the failing Go test, corrected the rule, verified it and produced the ZIP. Restarting the Mac office and synchronizing twice yielded 27 distinct ledger events and byte-identical copies of the same five artifacts, including the failure. This exercises the release protocol between two operating systems on one physical computer. Test a real off-device deployment before relying on laptop sleep or network availability.

A host-only tunnel can carry the protocol while real servers use independently verified TLS identities. Never forward an owner token to an unknown peer. A remote office needs its own credentials, model access, runtime tools and budget before it can resume work.
