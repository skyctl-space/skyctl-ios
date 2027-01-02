# 0014. Downloads go in a folder per box, out of the backup

- Status: Accepted
- Date: 2027-01-02

## Context

Downloads were saved in the top of `Documents`, which iCloud backs up, and nothing removed them: a night of FITS or SER files would fill the phone's backup and stay after "Forget this box". Files access to `Documents` is a feature the README has promised (`UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace`).

## Decision

Keep `Documents` (so the Files app shows them and the share sheet works as before), but in a folder per box, `<name> (<4 characters of the id>)`, marked `isExcludedFromBackup` (the mark covers what is inside). "Forget this box" removes the folder, also one made under an older name of the box (the id characters end every folder name). Files saved before this change stay where they are.

## Alternatives considered

- `Caches` or `tmp`: the system may empty them while the person still needs a night's files, and the Files app would not show them.
- A folder named by the id only: unreadable in the Files app.

## Consequences

A renamed box leaves its old folder name until it is forgotten. The share sheet copies what it is given, so sharing is unchanged.
