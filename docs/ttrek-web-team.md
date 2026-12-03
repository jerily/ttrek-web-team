# Team commands

Mount `ttrek-web-team` with `ttrek-web-user`. The handler command is `team`. The roster HTTP route uses `::app::team_handler`.

## team membership workspace

Returns the signed-in member’s authorized scope fields, including `workspace_id`, `role`, and `person_id` when available. The application’s workspace policy applies. A denied workspace raises 403.

## team roster workspace ?page?

Returns a list of up to 20 active member dictionaries from the configured roster query. Each has `public_id`, `name`, and `role`. Page numbering starts at 1. The owner policy controls access.

```tcl
set scope [team membership $workspace]
if {[dict get $scope role] eq "owner"} {
    set members [team roster $workspace]
}
```

## team invitation operation ?argument?

`context` returns `verified` and the mounted invitation `url`. `issue $email` queues the invitation URL and code through `email send` and returns the code and its digest. It requires a writable member request with `ttrek-web-mail-sender` mounted. The team form also supplies the workspace name and role label for the message. `digest $code` computes the digest for the signed-in member’s verified address. The legacy `invitation issue` command only generates a credential. The owner-only team routes handle issuing, storing, and delivering invitations.
