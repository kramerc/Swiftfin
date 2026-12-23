# AGENTS.md

- Do not open Pull Requests against the upstream repo (`jellyfin/Swiftfin`). Open them against this fork (`kramerc/Swiftfin`), with `kekra/1.7.2` as the base.

## Merging Pull Requests

Only merge a Pull Request when asked to. Pull Requests to this fork are squashed and merged:

- **Subject:** keep the default of GitHub, including the PR number. Do not pass a subject.
- **Body, one commit:** keep the default of GitHub, which is the body of the commit. Do not pass a body.
- **Body, multiple commits:** replace the default list of commits with a short summary of the changes. Keep the `Co-Authored-By` trailers of the commits, without duplicates, at the end.

```sh
# One commit
gh pr merge <number> -R kramerc/Swiftfin --squash

# Multiple commits
gh pr merge <number> -R kramerc/Swiftfin --squash --body-file <file>
```

The defaults depend on the "Default message" setting for squash merging in the repo, which is `COMMIT_OR_PR_TITLE` for the title and `COMMIT_MESSAGES` for the message.
