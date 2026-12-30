# A sailor starts working in a project with more than one folder

Goal: when the app's project spans several repos, the app starts a sailor's chat in a container folder with one worktree per repo inside. Today that sailor comes up with no tools and nobody is told. It must work, in the one worktree of its project.

- [x] **R1** A test with this layout (container without `.git`, one worktree per repo inside) fails on the old code and passes now.
- [x] **R2** The sailor works in `<start folder>/<project>` when that is a worktree of its project. Every check that runs for a one-folder start also runs on that folder: `.git` is a file, top level equals the folder, the owner check, no submodules. One exception, for both layouts: gitlinks whose folder is missing or empty, with no symlink on the way and no `.gitmodules` in HEAD or on disk. The box closes those paths for writing, and the sync refuses the turn when anything appears there. Any other folder without `.git` stays idle.
- [x] **R3** The other repo's worktree and its git data stay out of the box: not readable, not writable.
- [x] **R4** A second turn finds its own chat history, and paths in messages point to the right folder. Two sailors in one container never take over each other's history: the second comes up idle, with the reason, while the first one's worktree is there. Cleaning up one worktree never removes another's link.
- [x] **R5** A sailor that comes up idle after a hand-out shows in `shipyard next` as failed to start, with the reason, until a turn runs or the piece is dropped.
- [x] **R6** The one-folder start gives the same box, arguments and paths as before.
- [x] **R7** No sailor may read or write more than before; a repo with such empty gitlinks, idle until now, starts with the normal box. The captain block, merge guard, question check, vice admiral and ranks are unchanged.

Accepted limits:
- A chat that already ran idle in a container cannot be resumed; start a new chat.
- A piece whose sailor failed to start holds its sailor and files until it is dropped and queued again.
- If a sailor ran idle in a container first, the app has already made a real history folder there. The next good sailor in that container stops with an error that names the folder, and `shipyard next` does not list it.

## Sign-off

Whole self-test at a4a6f76: 2107 passed, 0 failed. Fourth isolated review: satisfies the plan, nothing Critical or Required.

- [x] **R1** test "a sailor started in the folder over the worktrees has its tools, not idle"
- [x] **R2** tests "anything but a good worktree of the project inside stays idle" and the gitlink tests (works with empty ones; content, a repo, a symlink, a file, .gitmodules or a pattern path stays idle)
- [x] **R3** test "the other repo's worktree and git data are neither readable nor writable"; also run in a real box on an earlier commit
- [x] **R4** tests on the second turn's history, the second sailor in one container, and the cleanup under the history lock
- [x] **R5** the "idle start" tests, with "a failed start clears the old mark"
- [x] **R6** tests "idle mode is as before" and "the same worktree started directly links itself"
- [x] **R7** tests on closed gitlink paths; the diff touches no script of the captain block, merge guard, question check, vice admiral or ranks
