# ttrek-web-team

This private Tcl package supplies safe handler modules, a tpersist schema, roster and invitation pages, and OpenAPI request schemas. Load the package in a trusted launcher. Its resources are under `$::ttrek::web::team::root`. Install the SQL once and load the Tcl modules in the application's handler interpreter. Example SAAS demonstrates the composition in `standalone.tcl`.

Each workspace has active memberships keyed by workspace and account ID. Owner-only actions issue or revoke seven-day, recipient-bound invitations, change roles and deactivate members. Accepting a pending invitation uses a conditional update in the same request transaction as enrollment. Reissuing an invitation invalidates the old link.

The application supplies these policy and presentation procedures in `::app`:

| Procedure | Contract |
| --- | --- |
| `owner_scope request user`, `owner_denied request user` | Return an authorized workspace with `workspace_id`, or the denial response. |
| `team_roles`, `role_label role` | Return a dictionary of assignable role IDs and labels, and a label for any stored role. Ownership is reserved. |
| `team_workspace workspace now` | Return `name` and a boolean `available` for invitation acceptance. |
| `team_member_changed workspace person user active` | Transactional enrollment/removal hook. An app without a directory can use an empty procedure. The stable person ID survives removal. |
| `team_roster_query` | Return a query selecting active members with `public_id`, `role`, and `name`, filtered on the `:workspace` parameter. Display names can come from an app directory or the member ID. |
| `team_home workspace`, `workspace_url workspace path ?values keys?` | Select the destination after joining and build workspace-relative URLs. |

The page handlers use the app's shared `scoped`, `page_fields`, `string_fields`, `day_label`, and `initials` helpers and its base, site and team-navigation templates. Apps can also reuse the membership operations with their own routes and views. The schema accepts application-defined role names.
