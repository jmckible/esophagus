# Importing from the iPhone share sheet

**Not yet tried on a phone.** These steps follow the endpoint as built and Apple's Shortcuts actions as documented; expect to adjust a name or two when setting it up.

A page shared from Safari is sent as the browser rendered it, so it works for sites that turn a server away (a browser check) and for paywalls you're logged into. The server still fetches the recipe's photo itself, so a photo behind the same wall may be missing.

The address and your token are on the new-recipe page, under **From your phone's share sheet**. The token is a password for this one endpoint: anyone with it can add imports to the cookbook. To replace it, run `User.find_by!(email: '…').regenerate_import_token` with your email in `kamal console` (there is no button yet), then paste the new one into the shortcuts.

## From Safari

1. In Shortcuts, make a new shortcut. In its details, turn on **Show in Share Sheet** and have it receive **Safari web pages** and **URLs**.
2. Add **Run JavaScript on Web Page** with:
   ```js
   completion(document.documentElement.outerHTML)
   ```
   This action is only offered when the shortcut runs from Safari's share sheet.
3. Add **Get Contents of URL**:
   - URL: the address from the new-recipe page (`https://es.ophag.us/imports`)
   - Method: POST
   - Headers: `Authorization` set to `Bearer`, a space, and the token
   - Request Body: JSON, with `url` set to the Shortcut Input's URL and `body` set to the JavaScript Result
4. Add **Get Dictionary Value** for `message` from the Contents of URL, then **Show Notification** with it.

## From other apps

Other apps share a URL and nothing to run JavaScript on. Make a second shortcut that receives **URLs** only, with the same **Get Contents of URL** step but a JSON body of just `url` (the Shortcut Input), and the same notification. The server fetches that page itself, as the link field on the new-recipe page does. (One shortcut with an **If** on the input type would do the same.)

## What comes back

A successful request answers 201 with JSON:

```json
{ "state": "pending", "existing": false, "url": "https://es.ophag.us/imports/12", "message": "Importing smittenkitchen.com" }
```

`state` is `pending` or `running` while it works, `failed` with the reason in `message`, or `done` when the link was imported before (`message` names the recipe). `existing` says whether the link was already imported or under way. The import then shows under Trying on the index.

Anything else is an error: 401 for a missing or wrong token, 422 with `error` for a link that isn't a web address or a page over 5 MB, 413 for a request too large to read.
