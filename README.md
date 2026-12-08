# ttrek-web-team

Mount this package with accounts in an application's `app.json`.

```json
"mounts": [
  {"package": "ttrek-web-user", "prefix": "/user"},
  {"package": "ttrek-web-team", "prefix": "/people"}
]
```

The roster is at `/people/team?team=WORKSPACE_ID` and recipients redeem emailed codes at `/people/invite`. Mount at `/` for `/team` and `/invite`. The package manifest owns the methods, access checks and request schemas for the team and invitation routes. The hosted runtime loads its safe Tcl modules, SQL and templates. Standalone launchers call `::ttrek::web::team::mount -prefix /people` to get the package root and planned routes, and run the handlers in the app's safe interpreter.

After your workspace creation handler authorizes and creates a workspace, call `::app::enroll_workspace $workspace $user owner` in that transaction. The default policy checks active memberships, reserves invitations and roster changes for owners, and offers member and viewer roles.

Workspace owners with `groups.manage` can optionally link an account group using `team link-group` or **Admin Console → Workspace Groups**. Active members inherit the group and its permissions. Removing a member revokes the group access granted by that workspace. Handlers read the linked name with `team group`. [Team commands](docs/ttrek-web-team.md#link-an-account-group)

Owners can edit the workspace display name for any active member, including themselves. The default follows the public account profile. **Use profile name** clears the override. Removing and reinviting an account reactivates the same membership ID.

To send invitations, mount `ttrek-web-mail-sender` alongside accounts and the team package. Owners invite by email and choose a role. The recipient can create an account after the email arrives. Sign in with the verified destination address and enter the code at `/people/invite`. Codes are single-use, expire in seven days, and rotate on resend. The limits are one send per address per minute and 20 distinct recipients per workspace per hour.

The trusted host binds the package’s `invitation` command with the configured origin and the current account record. It generates codes from cryptographically random bytes, stores their digests and queues delivery through `email send`. Memberships continue to use stable account IDs.

Define these procedures in the application’s safe `::app` namespace to override the defaults.

| Procedure | Contract |
| --- | --- |
| `owner_scope request user`, `owner_denied request user` | Return an authorized workspace with `workspace_id`, or the denial response. |
| `team_roles`, `role_label role` | Return a dictionary of assignable role IDs and labels, and a label for any stored role. Ownership is reserved. |
| `team_workspace workspace now` | Return `name` and a boolean `available` for invitation acceptance. |
| `team_home workspace`, `workspace_url workspace path ?values keys?` | Select the destination after joining and build workspace-relative URLs. |

Team roster and invitation pages load [the default team stylesheet](assets/team.css) from `_assets/team.css` under the mount prefix. Its scoped cascade layer lets app styles override the defaults.

Applications can override the default `layout-base.jinja`, `layout-site.jinja`, and `team-navigation.jinja` layouts and the `page_fields` and `workspace_home` procedures. Apps can also reuse the membership operations with their own routes and views. The schema accepts application-defined role names.

## Generated app handlers

Read the package’s command signatures, permissions, and examples in the [handler command reference](docs/ttrek-web-team.md).
