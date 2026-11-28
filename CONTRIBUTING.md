# Contributing

Thank you for looking into TN5250 for iPhone and iPad. Reports, ideas and code are welcome.

## Reporting a problem

Open an issue and say:

- the version and build of the app (Settings, About), the device and its iOS version;
- what you did, what you expected and what happened;
- the kind of screen it happened on (a menu, a subfile, a window, SEU, ...).

Please leave out host names, user names, passwords and anything from a production
screen. A problem that shows on [PUB400.COM](https://pub400.com) is the easiest to
follow up.

## Sending a change

1. Open an issue first when the change is more than a small fix, so the direction is
   agreed before you spend the time.
2. Keep a pull request to one subject.
3. The engine has tests: `cd core` and `go test ./...` must pass, and a change to the
   engine comes with a test. The tests run without a host (recorded data streams and
   fake host servers); do not add tests that need a real system.
4. The app has no Mac-free compiler: the workflow builds it and takes a picture of every
   screen in a simulator. Look at the pictures of your run (artifact
   `ios-swift-simulator`) before you ask for a review.
5. No names of companies, hosts or users, and no passwords, in code, tests, pictures or
   commit messages.

## The license of your contribution

The app is published under the GNU Affero General Public License, version 3 or later.
The terms of the App Store do not fit that license, so the copyright holder publishes
the app there under a separate permission.

By sending a pull request you agree that:

- your contribution is your own work, or you have the right to send it;
- it is licensed under the AGPL, version 3 or later, like the rest of the source;
- the copyright holder of this project may also publish it as part of the app on the
  App Store and through TestFlight, under the terms those need.

Say so in the pull request with the line:

```
I agree to the contribution terms in CONTRIBUTING.md.
```

## What is out of scope

- Features that copy the paid products of others.
- Analytics, crash reporting services, accounts or advertising of any kind.
