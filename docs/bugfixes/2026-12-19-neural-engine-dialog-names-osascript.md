# 2026-12-19 Restart…'s password dialog said "osascript", and macOS's line said "Checking…" for a minute

## Symptom

The user's first try of 0.18.86 (signed, notarized). Settings › General › Neural Engine › Restart…: macOS's password dialog was
titled **"osascript"**, with a black `exec` icon, above SkyCut's own sentence: what asks for an administrator's password didn't say
who it is. And the rows "SkyCut" / "macOS" didn't explain themselves: the second one said "Checking…" for a minute ("is that
normal?"), and its sentences called the service's work macOS's own.

Hardened on the way: the script that runs as root was started from SkyCut's environment, which any program of the same user can
write to. Nothing was shown to get through it (below).

## Root cause

- macOS names the **process that asks** for the rights. The plan ran the script in a child `/usr/bin/osascript`, so that SkyCut could
  end it; whether the dialog would name SkyCut was left to the manual list (plan 8.1, item 1), which needs a signed build and a
  person, so it was first seen on the release.
- Busy or idle came only from two readings a minute apart. That minute is right for the rule that decides "stuck"; the row showed the
  same verdict and waited for it too.
- The service is one queue for every app; SkyCut can read that it is busy, not for whom.
- `do shell script` starts `/bin/sh` with the environment of the process that asks. A **plain** `/bin/sh` takes options and functions
  from there: run as this user, `SHELLOPTS=xtrace` with a command in `PS4` ran that command, and an exported function named `[`
  answered yes to each of the root script's checks, so it went on to its kill (of a `sleep` of the probe's). **macOS's root start is
  expected to ignore both**: its launcher (`Security.framework/authtrampoline` on macOS 26.7.3, read in its code) starts the shell
  with `_BASH_IMPLICIT_DASH_PEE=-p`, bash's privileged mode, and with that variable a shell of this user took neither. Apple doesn't
  document it, and it wasn't tested as root. So 0.18.86 was not shown to be open to this, and probably wasn't.

## Fix

- `NeuralEngineRestart` calls the same root script through `NSAppleScript` in SkyCut's own process, on a thread of its own: the pid,
  the start line and the prompt are the values of a handler call, never source. With the child went SkyCut's Cancel, its ten minutes
  and the wait at quitting: macOS's dialog has its own Cancel, and nothing of SkyCut's waits for it.
- Each click makes a script of its own (macOS allows a script for five minutes once its password was given).
- Hardened: `SHELLOPTS` is taken out of SkyCut's environment before the call, and the command hands over to a shell with an empty
  environment (`exec /usr/bin/env -i /bin/sh -c`) before any check of the root script runs. The script is safe without relying on
  how macOS starts its shell.
- While the service's line shows (Settings, the pill's popover) and can't say busy or idle, a quick reading every 5 s decides it
  (`NeuralEngineState.glance`); the rules for stuck never see those.
- The two lines are "SkyCut's recognition and voices" and "macOS service shared by all apps", the same wherever they show, and no
  sentence says that the service works for macOS alone.

## Verification

`scripts/check-neural-engine.sh`: 19 hostile texts as each of the three values through the same call with a harmless copy of the
script; the two kinds of planted environment (each first shown to take over a plain shell); errors by their numbers; every outcome
against a recorder; a process of the check's that quits under a script that takes a minute; the line within two readings 5 s apart,
and stuck the same with and without quick readings. `checks/neural-engine-wiring.sh`: one file makes an AppleScript, one constant is
called, nothing cancels or waits for it, no sentence calls the service's work macOS's own. Each was red without its fix.

Not verified here, because no check may show the dialog: its title and icon, that it goes when SkyCut quits, and a second click
within five minutes ([the Neural Engine](../architecture/neural-engine.md) section 3, item 1).

## Lessons

- A system prompt names the process that asks, not the App that started it. What the person must trust is looked at on a signed
  build before the release, not after it.
- A script that will run as root gets an empty environment of its own: its checks are only as good as the shell that runs them. But a
  trick shown on a plain shell of the user says nothing yet about the one macOS starts as root: look at how that one is started
  before calling it open.
- A verdict that needs a long window for a rule needn't make the person wait for it: show what two quick looks already say.
