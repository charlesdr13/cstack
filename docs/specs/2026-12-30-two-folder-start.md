# A sailor starts working in a project with more than one folder

Goal: when the app's project spans several repos, the app starts a sailor's chat in a container folder with one worktree per repo inside. Today that sailor comes up with no tools and nobody is told. It must work, in the one worktree of its project.

- [ ] **R1** A test with this layout (container without `.git`, one worktree per repo inside) fails on the old code and passes now.
- [ ] **R2** The sailor works in `<start folder>/<project>` when that is a worktree of its project. Every check that runs for a one-folder start also runs on that folder: `.git` is a file, top level equals the folder, the owner check, no submodules. One exception, for both layouts: gitlinks whose folder is missing or empty, with no symlink on the way and no `.gitmodules` in HEAD or on disk. The box closes those paths for writing, and the sync refuses the turn when anything appears there. Any other folder without `.git` stays idle.
- [ ] **R3** The other repo's worktree and its git data stay out of the box: not readable, not writable.
- [ ] **R4** A second turn finds its own chat history, and paths in messages point to the right folder. Two sailors in one container never take over each other's history: the second comes up idle, with the reason, while the first one's worktree is there. Cleaning up one worktree never removes another's link.
- [ ] **R5** A sailor that comes up idle after a hand-out shows in `shipyard next` as failed to start, with the reason, until a turn runs or the piece is dropped.
- [ ] **R6** The one-folder start gives the same box, arguments and paths as before.
- [ ] **R7** No sailor may read or write more than before; a repo with such empty gitlinks, idle until now, starts with the normal box. The captain block, merge guard, question check, vice admiral and ranks are unchanged.

Accepted limits:
- A chat that already ran idle in a container cannot be resumed; start a new chat.
- A piece whose sailor failed to start holds its sailor and files until it is dropped and queued again.

## Sign-off
