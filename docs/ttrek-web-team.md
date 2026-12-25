# Team commands

Mount `ttrek-web-team` with `ttrek-web-user`. The handler command is `team`. The roster HTTP route uses `::app::team_handler`.

## team membership workspace

Returns the signed-in member’s authorized scope fields, including `workspace_id`, `role`, and `membership_id`. The application’s workspace policy applies. A denied workspace raises 403.

## Link an account group

| Handler command | Result |
| --- | --- |
| `team create-group $workspace` | On a signed-in owner POST, create and link a dedicated group without permissions. Returns the existing link if present. |
| `team link-group $workspace $group` | Owner POST with `groups.manage`. Links an account group the owner belongs to and returns its name. Replaces any previous link. |
| `team group $workspace` | Returns the linked name for an authorized workspace member, or an empty string if no group is linked. |
| `team unlink-group $workspace` | Owner POST with `groups.manage`. Clears the link and returns an empty string. |

Verify CSRF in the handler before changing the link. For a new workspace, enroll its owner and call `team create-group $workspace` in the same transaction. Use the returned group name with `visibility group` and `group_name` on a files picker. Linking is optional. Existing active members inherit the linked group and its permissions, and new members inherit them upon joining. Removal, relinking and unlinking revoke the grants from this workspace. Configured memberships, direct assignments and grants from other workspaces still apply. Files already shared retain their assigned group.

With the admin console mounted, **Workspace Groups** lists the caller’s owned workspaces and assignable groups. The placement uses `team/workspace_groups` in `console/admin`.

## team roster workspace ?page?

Returns a list of up to 20 active member dictionaries with their effective workspace names. Each has `public_id`, `name`, and `role`. Page numbering starts at 1. The owner policy controls access.

```tcl
set scope [team membership $workspace]
if {[dict get $scope role] eq "owner"} {
    set members [team roster $workspace]
}
```

## team invitation operation ?argument?

`context` returns `verified`, `profile_complete` and the mounted invitation `url`. A workspace override cannot complete the account profile. `issue $email` queues the invitation URL and code through `email send` and returns the code and its digest. It requires a complete sender profile and a writable member request with `ttrek-web-mail-sender` mounted. The team form also supplies the workspace name and role label for the message.

Use the mounted invitation page for acceptance. The handler checks `digest $code` against pending invitations, then calls `prepare $code` on a verified POST to obtain the local return destination for the account profile. The account session holds the digest. After a successful profile save, `resume $reference` returns the digest only to that session with the same verified email and a complete profile. The final POST checks expiry, revocation, removal and workspace availability again before granting membership.
