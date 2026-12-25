# MediScript AI repository instructions

Read [MACOS_MIGRATION.md](MACOS_MIGRATION.md) before changing this project.
Keep it current as part of each implementation change so contributors can
reproduce the current workflow on another Mac.

- Update the relevant sections in the same change whenever setup commands,
  dependencies, environment variables, required assets, application entry
  points, test commands, or known setup failures change.
- Add a short entry to the guide's handoff history when a change affects
  application behavior or the contributor workflow. Record what changed,
  which checks actually ran, and which platform or service checks remain
  unverified. Keep entries specific enough to reproduce the result.
- Use paths relative to the repository and synthetic examples. Keep API keys,
  patient data, and machine-specific paths out of the guide.
