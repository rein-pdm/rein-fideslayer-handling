# fideslayer-handling

A [Rein](https://github.com/tupe12334/rein) program that handles the
FidesLayer run of one pull request head. The agent creates the run, plans it,
does each flow step for real, submits the result and reviews the run.

## Use

```sh
rein install -g github:rein-pdm/rein-pr-claim
rein install -g github:rein-pdm/rein-fideslayer-handling
rein start fideslayer-handling --input pr=<pr link> \
  --input head=<head sha or -> --input step=act --input text=-
```

- `head`: the full 40-character head sha that gets the run, or `-` for the
  present head.
- `step`: `act` runs the FidesLayer run. `not applicable` records that no flow
  applies.
- `text`: for `not applicable`, the text of the validation check. `-` for `act`.

## Result

For step `act`: `{approved, reason, no_mcp, no_flow}`.

- `approved`: the agent approved each run of the head.
- `no_flow`: no flow fits the pull request. Call the entry with step
  `not applicable` to record it.
- `no_mcp`: the FidesLayer token expired during the run.
- All false: blocked, and `reason` says why.

For step `not applicable`: `{recorded, switched_off, reason}`. `recorded` is
true when the pull request now has a not-applicable record. `switched_off` is
true when the workspace's not-applicable setting is off.

A pull request from a fork is blocked: no agent runs its code.

## Parts for callers

Callers can import only the entry, with its two steps: `act` and
`not applicable`.

- `early.rein`: the run that starts beside a review. Start it by its path.
- `scripts/fideslayer-early.sh`: the early run's script.
- `scripts/fideslayer-validation.sh <pr>`: the state of the `validation` check.

## Check

```sh
sh .githooks/pre-push
```

The tests load the installed `pr-claim` package
(`~/.config/rein/programs/npm/node_modules/pr-claim`). Install it with the
first command in "Use", or set `PR_CLAIM_DIR` to a copy of it.

## License

[PolyForm Shield 1.0.0](LICENSE).
