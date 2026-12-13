<p align="center">
  <img src="./docs/brand/logo.svg" width="84" alt="O Melhor Site · Packages">
</p>

# O Melhor Site · Packages

Distribution for the omelhorsite command line tools: a signed APT repository and
the tarballs behind the [Homebrew tap](https://github.com/omelhorsite/homebrew-oms), served as static files from
GitHub Pages at <https://omelhorsite.github.io/oms-packages>.

[APT](#install-with-apt) · [Homebrew](#install-with-homebrew) · [Releasing](#releasing)

| Tool | Version | What it is |
| --- | --- | --- |
| `oms` | 0.4.1 | Command line client for omelhorsite |
| `omsf` | 0.1.0 | Mounts OMS Storage as a local filesystem over FUSE |

No source code lives here. The tools are built from private checkouts on a
laptop and only the artefacts are committed.

## Install with apt

```sh
sudo apt-get install -y curl ca-certificates
sudo install -d -m 0755 /etc/apt/keyrings
sudo curl -fsSL https://omelhorsite.github.io/oms-packages/apt/oms.gpg -o /etc/apt/keyrings/oms.gpg
echo "deb [signed-by=/etc/apt/keyrings/oms.gpg] https://omelhorsite.github.io/oms-packages/apt stable main" \
  | sudo tee /etc/apt/sources.list.d/oms.list
sudo apt-get update
sudo apt-get install -y oms omsf
```

Architectures are `amd64` and `arm64`. The signing key fingerprint is
`666BA45F283ACFF3DB4629E170E25556B899B057`.

`oms` depends on `nodejs (>= 20)`. Debian 13 and Ubuntu 24.04 have it; Debian 12
ships node 18, so add [NodeSource](https://github.com/nodesource/distributions)
first. `omsf` depends on `fuse3`.

## Install with Homebrew

```sh
brew tap omelhorsite/oms https://github.com/omelhorsite/homebrew-oms
brew trust omelhorsite/oms
brew install oms
brew install omsf   # Linux only for now
```

Homebrew will not load a formula from a third-party tap until the tap is
trusted, so `brew trust` is required rather than advisory.

## Layout

```
apt/
  oms.gpg                        public signing key, dearmored, for signed-by
  oms.asc                        the same key, armored
  dists/stable/
    Release InRelease Release.gpg
    main/binary-{amd64,arm64,all}/Packages
  pool/main/o/{oms,omsf}/*.deb
releases/<tool>/<version>/<tool>-<version>-<os>-<arch>.tar.gz(.sha256)
tools/                           the release scripts
```

Only uncompressed `Packages` files are published. GitHub Pages serves `.gz`
files with a `Content-Encoding` header that makes clients decompress them in
flight, which breaks the checksums in `Release`.

## Releasing

Everything runs locally; there is no CI. Debian tooling and the Rust toolchain
run in containers, so the only things needed on the machine are Docker, `bun`
and `git`.

```sh
tools/gen-key.sh        # once, ever; writes the key to ~/.oms-packages/signing
tools/build-oms.sh      # reads ~/Documents/omelhorsite-cli
tools/build-omsf.sh     # reads ~/Documents/omelhorsite-fuse
tools/publish.sh        # signs, commits and pushes this repo and the tap
tools/verify.sh         # installs from the live site in clean containers
```

`publish.sh` refuses to run against a dirty tree, is safe to repeat, and prunes
each tool to the last 3 versions. `index.html`, `README.md` and the
tap formulas are generated from `tools/templates` and `tools/config.sh`, so
moving the site to another domain is one change to `BASE_URL` and one more
publish.

The private signing key lives only in `~/.oms-packages/signing` and a password
manager. It is not in this repository and not recoverable from it.
