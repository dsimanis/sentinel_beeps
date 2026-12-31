# App sources

## Rules changes must not break

- An unknown hardware reading never counts as a disconnect.
- Disarming needs Touch ID or the Mac password. The only exception is the opt-in iMessage reply. This includes quitting: termination is canceled while armed.
- The recipient is always entered explicitly by the user, never inferred from Contacts or the signed-in account.

## Untested code

`SentinelService.swift`, `App.swift` and `Panel.swift` aren't compiled into the tests, so arming, disarming and authentication are untested. A passing `make test` says nothing about them. When you change them, say so and list what to check by hand. Put logic that can be tested in a `CORE` file.

## Concurrency

- `SentinelService` is `@MainActor`; `AlarmAudio` keeps all playback state on its own serial queue.
- Async callbacks in `SentinelService` compare `session` before acting, so a result that arrives after disarming is dropped. New callbacks need the same check.
