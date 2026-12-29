# fideslayer-handling

A [Rein](https://github.com/tupe12334/rein) program that handles the
FidesLayer run of one pull request head. The agent creates the run, plans it,
does each flow step for real, submits the result and reviews the run.

## Use

```sh
rein install -g github:rein-pdm/rein-fideslayer-handling
rein start fideslayer-handling --input pr=<pr link> --input head=-
```

`head` is the head sha that gets the run, or `-` for the present head.

## Result

`{approved, reason, no_mcp, no_flow}`:

- `approved`: the agent approved each run of the head.
- `no_flow`: no flow fits the pull request. Record it with `act/not_applicable`.
- `no_mcp`: the FidesLayer token expired during the run.
- All false: blocked, and `reason` says why.

A pull request from a fork is blocked: no agent runs its code.

## Parts for callers

- `act`: the run without the fork question.
- `from_fork`: the fork question.
- `act/not_applicable`: record that no flow applies.
- `early.rein`: the run that starts beside a review. Start it by its path.
- `scripts/fideslayer-validation.sh <pr>`: the state of the `validation` check.

## Check

```sh
sh .githooks/pre-push
```
