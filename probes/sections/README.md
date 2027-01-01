# Sections Probe (phase 0)

A throwaway app that tests whether Apple's private ReminderKit framework can list, create and
assign Reminders list sections. It is not part of Reminders MCP and changes none of its code.

- Writes only to the list `MCP-Test` (created if missing), and only to reminders and sections it
  created itself. Deletes nothing. No network, no AppleScript, no Reminders database access.
- `src/ProbeCore.m` holds the checks, `src/main.m` the window and the background agent.
- Like Reminders MCP, the checks run in a launchd agent registered with `SMAppService` from an
  ad-hoc signed bundle without entitlements. The bundle has its own identifier, so it holds only
  the permissions granted to it.
- The report is `Sections-Probe-Report.txt` in the home folder. It contains the macOS version, the
  ReminderKit method names and the probe's own reminders, and nothing from other lists.

`build.sh` builds the app for Apple silicon, on macOS with the Xcode command line tools or on Linux
with clang and lld. Both use the hand-written declarations in `src/` instead of Apple's headers; on
macOS the linker checks them against the real frameworks. The workflow `sections-probe.yml` builds it
on macOS and uploads the app. `test/run.sh` runs the logic against stand-ins for EventKit and
ReminderKit; that says nothing about how the real frameworks behave.

The ReminderKit names come from the public notes in JoeCotellese/iMCP #35 and #39 and
neo-the-on3/reminders #25 and #27. No code was copied.
