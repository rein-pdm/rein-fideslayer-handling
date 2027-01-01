# fideslayer-handling

A [Rein](https://github.com/tupe12334/rein) program that handles the
FidesLayer run of one pull request head. The agent creates the run, plans it,
does each flow step for real, submits the result and reviews the run.

## Use

```sh
rein install -g github:rein-pdm/rein-fideslayer-handling
rein start fideslayer-handling --input pr=<pr link> \
  --input head=<head sha or -> --input step=act --input text=-
```

- `head`: the full 40-character head sha that gets the run, or `-` for the
  present head.
- `step`: `act` runs the FidesLayer run. `not applicable` records that no flow
  applies.
- `text`: for `not applicable`, the text of the validation check. `-` for `act`.

## License

[PolyForm Shield 1.0.0](LICENSE).
