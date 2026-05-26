# brew-tap/

This directory is a **template** for the Homebrew tap repo that ships Claude Switch.
It is not loaded from here. To actually ship releases:

1. Create a public GitHub repo named `homebrew-tap` under your account:
   `https://github.com/jafar-albadarneh/homebrew-tap`

2. Copy `Casks/claude-switch.rb` from here into the root of that repo,
   preserving the `Casks/` path.

3. After each release, update the cask's `version` and `sha256` (the
   `release.sh` script prints both) and push to the tap repo.

End users then install with:

```sh
brew tap jafar-albadarneh/tap
brew install --cask claude-switch
brew upgrade --cask claude-switch
```

See `RELEASING.md` in the main repo for the full release walkthrough.
