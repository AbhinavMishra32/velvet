# Contributing to Velvet

**Found a bug?** Open an issue with your Mac, your macOS version and the steps to see it again. Please leave out add-on links and keys, because they can contain your account.

**Have an idea?** Open an issue before you write much code, so nobody's evening is wasted.

**Sending a pull request?**

- Keep it to one thing, and run `./build.sh` first.
- If it changes how something looks or moves, add a screenshot or a short recording.
- No new dependencies outside the app. The build checks for that.
- Things in Velvet move from one place to another. They don't pop up.

The code in `Mobile/Shared` is made from `Sources` by `Mobile/port.py`, so change `Sources` instead.

Please don't add films, links to films, or add-ons that offer them. Contributions are licensed under [GPL-3.0](LICENSE).
