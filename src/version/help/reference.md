`sca version` prints three `key=value` lines, the same keys `/opt/sca/build-info` uses on an sca image, and nothing else, so a script can read them:

```bash
$ sca version
sca_version=v0.2.0-10-g54f5df8
sca_commit=54f5df8e631a
sca_commit_date=2026-12-05T13:19:57+02:00
```

`sca_version` is `git describe --tags` of the tree sca was built from: exactly the tag (`v0.2.0`) for a release, the tag plus the commits since it for a build past it. Both `sca_version` and `sca_commit` end in `-dirty` when the tree had uncommitted changes, and read `unknown` when sca was built outside a git checkout (or, for the version, with no `v*` tag in reach). The same version heads every `--help`. It needs no sca configuration and exits 0: include its output in a bug report.
