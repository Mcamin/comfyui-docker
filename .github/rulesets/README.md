# Repository rulesets

GitHub keeps rulesets in the repository settings, not in files. The JSON files here are the
reviewed definitions; a change is applied after its pull request is merged, either in
Settings → Rules → Rulesets → New ruleset → Import a ruleset, or with the REST API
(`POST /repos/{owner}/{repo}/rulesets`, or `PUT …/rulesets/{id}` to update an existing one).

| File | What it does |
| :-- | :-- |
| `protect-main.json` | The default branch cannot be force-pushed or deleted. Normal pushes, pull requests and CI are not affected. Nobody can bypass it, admins included. |
