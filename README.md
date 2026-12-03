# ttrek-web-team

Mount this package with accounts in an application's `app.json`.

```json
"mounts": [
  {"package": "ttrek-web-user", "prefix": "/user"},
  {"package": "ttrek-web-team", "prefix": "/people"}
]
```

The roster is at `/people/team?team=WORKSPACE_ID` and invite links are at `/people/invite/:id`. Mount at `/` for `/team` and `/invite/:id`. The package manifest owns the methods, access checks and request schemas for all six routes. The hosted runtime loads its safe Tcl modules, SQL and templates. Standalone launchers call `::ttrek::web::team::mount -prefix /people` to get the package root and planned routes, and run the handlers in the app's safe interpreter.

After your workspace creation handler authorizes and creates a workspace, call `::app::enroll_workspace $workspace $user owner` in that transaction. The default policy checks active memberships, reserves invitations and roster changes for owners, and offers member and viewer roles.

To send invitations, mount `ttrek-web-mail-sender` alongside accounts and the team package. Owners invite by email and choose a role. The recipient can create an account after the email arrives. Sign in with the verified destination address and enter the code at `/people/invite`. Codes are single-use, expire in seven days, and rotate on resend. The limits are one send per address per minute and 20 distinct recipients per workspace per hour. Existing account-ID links can still be accepted until they expire.

The trusted host binds the package’s `invitation` command with the configured origin and the current account record. It generates codes from cryptographically random bytes, stores their digests and queues delivery through `email send`. Memberships continue to use stable account IDs.

Define these procedures in the application’s safe `::app` namespace to override the defaults.

| Procedure | Contract |
| --- | --- |
| `owner_scope request user`, `owner_denied request user` | Return an authorized workspace with `workspace_id`, or the denial response. |
| `team_roles`, `role_label role` | Return a dictionary of assignable role IDs and labels, and a label for any stored role. Ownership is reserved. |
| `team_workspace workspace now` | Return `name` and a boolean `available` for invitation acceptance. |
| `team_member_changed workspace person user active` | Transactional enrollment/removal hook. An app without a directory can use an empty procedure. The stable person ID survives removal. |
| `team_roster_query` | Return a query selecting active members with `public_id`, `role`, and `name`, filtered on the `:workspace` parameter. Display names can come from an app directory or the member ID. |
| `team_home workspace`, `workspace_url workspace path ?values keys?` | Select the destination after joining and build workspace-relative URLs. |

Team roster and invitation pages load [the default team stylesheet](assets/team.css) from `_assets/team.css` under the mount prefix. Its scoped cascade layer lets app styles override the defaults.

Applications can override the default `layout-base.jinja`, `layout-site.jinja`, and `team-navigation.jinja` layouts and the `page_fields` and `workspace_home` procedures. Apps can also reuse the membership operations with their own routes and views. The schema accepts application-defined role names.

## Generated app handlers

Read the package’s command signatures, permissions, and examples in the [handler command reference](docs/ttrek-web-team.md).
