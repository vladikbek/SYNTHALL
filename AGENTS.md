# Working on SYNTHALL

Build for Apple silicon and macOS 13 or later. Keep source, examples and documentation in English.

- Run `./scripts/build.sh` and `./scripts/test.sh` before shipping. The offline suite must work without credentials.
- Keep the VST class ID, parameter IDs and serialized patch format stable. Test old state in a fresh process.
- Keep the audio callback free of file I/O, allocation, locks, model calls, Python and UI work.
- Treat prompts, attachments and imported patches as untrusted data. Validate generated graphs twice. Never execute generated Python directly.
- Use eight useful controls by default. Include Release, map velocity to the playing style and give the mod wheel an audible purpose. Check short, held and overlapping notes.
- Preserve the musician's current sound and automation slots during edits. A failed generation must leave playback intact.
- Keep one conversation per instance. Use plain replies in the musician's language and short descriptive English preset names and tags.
- Never commit private samples, prompts, credentials, machine paths, user libraries, logs or build products.
