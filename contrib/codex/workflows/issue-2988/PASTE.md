# Apply the A16 workflow change

Merge the planner change first. Then replace the entire `.github/workflows/checks.yml` file with the `checks.yml` beside this note. The copy is based on `00cb28ce`. If the live workflow has changed since then, combine the edits before pasting so neither change is lost.

A branch that changes a hashed A16 input now needs a fresh fixture record. Other branches and main keep their current behavior.
