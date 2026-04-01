# Employee Access

This guide explains how employees get access to the web product and the private Chrome extension.

## Web Access

Employees open the product at:

```text
https://box.company.com/auth
```

For local testing:

```text
http://localhost/auth
```

## Account Creation

Right now the product includes both sign-in and self-service registration on `/auth`.

That means:

- employees can create accounts directly on the sign-in page
- a separate invite flow is not required yet
- the same credentials work in both the web app and the extension

## How To Distribute the Extension

Recommended options:

1. Chrome Enterprise or Google Admin deployment inside the company
2. Private or unlisted publishing in the Chrome Web Store
3. Internal ZIP distribution for pilot users
4. `Load unpacked` only for developers and internal testing

## Recommended Rollout

For a small internal team:

1. Bring up the web product and make sure sign-in works
2. Build the extension package for your company
3. Share the web product URL with employees
4. Distribute the extension through your internal channel
5. Ask employees to sign in to the extension with the same email and password they use in the web app

## Employee Flow

1. Open the web product and create an account on `/auth`
2. Install the extension
3. Sign in to the extension
4. Record and upload videos
5. Open videos, transcripts, and AI documents in the web app

## Admin Checklist

- the web product is reachable from employee devices
- the extension is built with the correct `app` and `api` origins
- API and STT health checks are green
- the AI key is configured if AI features should be enabled
