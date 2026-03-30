# Employee Access

This guide explains how employees get access to the web product and the private Chrome extension.

## Web access

Employees open the product at:

```text
https://box.company.com/auth
```

For local testing:

```text
http://localhost/auth
```

## Account creation

The current product includes both sign-in and self-registration on the `/auth` page.

That means:

- employees can create their own accounts directly from the web login page
- no separate invite flow is required today
- the same credentials are used in the web app and in the extension

## Extension access

Recommended distribution options:

1. Chrome Enterprise or Google Admin deployment inside the company
2. Private or unlisted Chrome Web Store distribution
3. Internal ZIP delivery for controlled pilots
4. `Load unpacked` only for developers and internal testing

## Recommended rollout

For a small internal rollout:

1. Start the web product and confirm login works
2. Build a company-branded extension package
3. Give employees the app URL
4. Distribute the extension through your internal preferred channel
5. Ask employees to sign in inside the extension with the same email and password they use on the web

## What employees actually do

1. Open the web product and create an account on `/auth`
2. Install the extension
3. Sign in inside the extension
4. Record and upload videos
5. Open videos, transcripts, and generated documents in the web app

## Admin checklist

- the web app is reachable from employee machines
- the extension is built with the correct app and API origins
- the API and STT health checks are green
- AI key is configured if AI generation should be enabled
