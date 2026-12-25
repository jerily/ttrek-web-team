# ttrek-web-team

Team uses the signed-in account session for invitations. Install User 3.0.6 or later and, for standalone apps, Host 0.3.10 or later. Upgrade these packages together.

Mount this package with accounts in an application's `app.json`. The [package manifest](app.json) maps route methods to request operations in [`api/`](api/).

```json
"mounts": [
  {"package": "ttrek-web-user", "prefix": "/user"},
  {"package": "ttrek-web-team", "prefix": "/people"}
]
```

Team declares its account name requirement in [`mount.requiresInputs`](app.json). Both hosts use the core manifest validator to reject configurations with neither name setting enabled. The following `etc/config.ini` configuration requires first and last names and allows an optional public display name.

```ini
[account]
collect_names=true
collect_display_name=true
```

For a display name alone, set `collect_names=false` and `collect_display_name=true`. With first and last names enabled, the first name supplies the public label when the display name is blank. The surname stays private. A username alone cannot satisfy Team’s profile requirement.

The roster is at `/people/team?team=WORKSPACE_ID` and recipients redeem emailed codes at `/people/invite`. Mount at `/` for `/team` and `/invite`. The package manifest owns the methods, access checks and request schemas for the team and invitation routes. The hosted runtime loads its safe Tcl modules, SQL and templates. Standalone launchers call `::ttrek::web::team::mount -prefix /people` to get the package root and planned routes, and run the handlers in the app's safe interpreter.

After your workspace creation handler authorizes and creates a workspace, call `::app::enroll_workspace $workspace $user owner` in that transaction. To give the workspace a dedicated account group, call `team create-group $workspace` after enrollment and before committing. The default policy checks active memberships, reserves invitations and roster changes for owners, and offers member and viewer roles.

Workspace owners with `groups.manage` can optionally link an account group using `team link-group` or **Admin Console → Workspace Groups**. Active members inherit the group and its permissions. Removing a member revokes the group access granted by that workspace. Handlers read the linked name with `team group`. [Team commands](docs/ttrek-web-team.md#link-an-account-group)

All four tables are declared in [sql/team.json](sql/team.json). Team maintains `team_workspace_group_links` and `team_workspace_group_members` through the group commands and roster writes. The host registers Team’s membership provider with the account store. Roster changes and inherited group changes commit together.

Members manage their names in their account profiles. The roster displays the public profile name unless a workspace name was previously saved. Team Members lets owners manage roles and access. Removing and reinviting an account reactivates the same membership ID.

To send invitations, mount `ttrek-web-mail-sender` alongside accounts and the team package. Senders with incomplete profiles must add their own name before sending. Owners enter the recipient’s email and choose a role. The recipient can create an account after the email arrives.

Sign in with the verified destination address, enter the code at `/people/invite`, then confirm or edit your account profile. Saving updates the account across workspaces. Review the workspace and role and select **Join workspace**. Only this last step accepts the invitation and grants access. Starting another valid invitation in the same session replaces the pending confirmation. You can enter the earlier code again while it remains valid.

Codes are single-use, expire in seven days, and rotate on resend. The limits are one send per address per minute and 20 distinct recipients per workspace per hour.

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

## Browser assets

The `cdn.files` list in [app.json](app.json) registers the browser files under `assets/`. The host supplies the package URLs in `ttrek_cdn`. Standalone templates retain the original local routes. Register new imports and stylesheets with their sibling files and release a new package version when the bytes change.
