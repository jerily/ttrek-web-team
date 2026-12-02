# Find a team's membership by the authenticated or invited account identifier.
proc ::app::membership {workspace member} {
    set q [persist db_where [scoped [persist db_select team_memberships] team_memberships] -expr {member_id = :member}]
    return [lindex [dict get [persist db_execute $q -params [dict create workspace $workspace member $member]] rows] 0]
}

# Enroll the owner or an invite recipient and attach their assignment record.
proc ::app::enroll_workspace {workspace user role} {
    set member [dict get $user id]
    set existing [membership $workspace $member]
    if {$existing ne {}} {
        if {[dict get $existing active]} {return}
        set q [persist db_values [persist db_update team_memberships] [dict create role $role active 1]]
        set q [persist db_where [scoped $q team_memberships] -expr {member_id = :member AND active = 0 AND role <> 'owner'}]
        set result [persist db_execute $q -params [dict create workspace $workspace member $member]]
        if {[dict get $result rowcount]} {team_member_changed $workspace [dict get $existing person_id] $user 1}
        return
    }
    set person [public_id person]
    team_member_changed $workspace $person $user 1
    set values [dict create public_id [public_id membership] workspace_id $workspace member_id $member person_id $person role $role]
    persist db_execute [persist db_values [persist db_insert team_memberships] $values]
}

# Page the owner's roster and invitation queue independently.
proc ::app::team_pager {workspace filters page_key page more} {
    set links {}
    foreach {direction step show} [list prev -1 [expr {$page > 1}] next 1 [expr {$more && $page < 10000}]] {
        set url {}
        if {$show} {
            set url [workspace_url $workspace [package_url ttrek-web-team /team] [dict replace $filters $page_key [expr {$page + $step}]] {page invite_page}]
            if {$page_key eq {invite_page}} {append url #invite-queue}
        }
        dict set links $direction [list S $url]
    }
    return [list M $links]
}

# Show the owner active members and unexpired, dismissible invitations for this team.
proc ::app::team_handler {request params user} {
    set scope [owner_scope $request $user]
    if {$scope eq {}} {return [owner_denied $request $user]}
    set workspace [dict get $scope workspace_id]
    set input [dict getdef $request input query {}]
    set page [dict getdef $input page 1]
    set invite_page [dict getdef $input invite_page 1]
    set q [team_roster_query]
    set q [persist db_offset [persist db_limit $q 21] [expr {($page - 1) * 20}]]
    set rows [dict get [persist db_execute $q -params [dict create workspace $workspace]] rows]
    set members {}
    foreach row [lrange $rows 0 19] {
        set fields [string_fields $row {public_id name role}]
        dict set fields initials [list S [initials [dict get $row name]]]
        dict set fields role_label [list S [role_label [dict get $row role]]]
        lappend members [list M $fields]
    }
    set member_pager [team_pager $workspace $input page $page [expr {[llength $rows] > 20}]]
    set q [persist db_where [scoped [persist db_select team_invites] team_invites] -expr {state = 'pending' AND expires_at > :now}]
    set q [persist db_order_by $q -expr {expires_at DESC, id DESC}]
    set q [persist db_offset [persist db_limit $q 21] [expr {($invite_page - 1) * 20}]]
    set rows [dict get [persist db_execute $q -params [dict create workspace $workspace now [clock seconds]]] rows]
    set invitations {}
    foreach row [lrange $rows 0 19] {
        set fields [string_fields $row {public_id member_id}]
        dict set fields role [list S [role_label [dict get $row role]]]
        dict set fields expires [list S [day_label [clock format [dict get $row expires_at] -format %Y-%m-%d]]]
        lappend invitations [list M $fields]
    }
    set invite_pager [team_pager $workspace $input invite_page $invite_page [expr {[llength $rows] > 20}]]
    set notices {invited {Invitation email queued.} updated {Member access updated.} removed {Member removed.} revoked {Invitation revoked.}}
    set fields [page_fields $user $scope team {Team members}]
    dict set fields csrf [list S [csrf issue]]
    set options {}
    dict for {key label} [team_roles] {
        lappend options [list M [dict create id [list S $key] label [list S $label]]]
    }
    dict set fields mail_enabled [list BOOL [dict exists $::app::mount_paths ttrek-web-mail-sender]]
    dict set fields roles [list L $options]
    dict set fields members [list L $members]
    dict set fields invitations [list L $invitations]
    dict set fields notice [list S [dict getdef $notices [dict getdef $input done {}] {}]]
    dict set fields member_pager $member_pager
    dict set fields invite_pager $invite_pager
    return [package_render team.jinja $fields]
}

# Revoke a pending invitation within its authorized workspace.
proc ::app::revoke_team_invite {workspace id} {
    set q [persist db_values [persist db_update team_invites] [dict create state revoked]]
    set q [persist db_where [scoped $q team_invites] -expr {public_id = :id AND state = 'pending'}]
    return [dict get [persist db_execute $q -params [dict create workspace $workspace id $id]] rowcount]
}

# Create invitations and update access; no submitted mode can grant or remove ownership.
proc ::app::manage_team {request params user} {
    set scope [owner_scope $request $user]
    if {$scope eq {}} {return [owner_denied $request $user]}
    set body [dict get $request input body]
    if {![csrf verify [dict get $body csrf]]} {return [respond 403 {Reload Team members and try again.}]}
    set workspace [dict get $scope workspace_id]
    set mode [dict get $body mode]
    set id [dict getdef $body entry_id {}]
    set role [dict getdef $body role {}]
    if {$mode in {invite role} && ($role eq {owner} || ![dict exists [team_roles] $role])} {return [respond 422 {Choose an assignable team role.}]}
    switch -- $mode {
        invite {
            set address [string tolower [string trim [dict getdef $body email {}]]]
            if {[string length $address] > 254 || ![regexp {^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$} $address]} {
                return [respond 422 {Enter a valid email address.}]
            }
            if {![dict exists $::app::mount_paths ttrek-web-mail-sender]} {return [respond 409 {Email invitations are unavailable.}]}
            set now [clock seconds]
            set q [persist db_select team_invites -expr {member_id, issued_at}]
            set q [persist db_where [scoped $q team_invites] -expr {issued_at > :since}]
            set recent [dict get [persist db_execute $q -params [list workspace $workspace since [expr {$now - 3600}]]] rows]
            foreach row $recent {
                if {[dict get $row member_id] eq $address && [dict get $row issued_at] > $now - 60} {
                    return [respond 409 {Wait a minute before sending another code.}]
                }
            }
            if {[llength $recent] >= 20} {return [respond 409 {The invitation limit for this workspace has been reached. Try again later.}]}
            set credential [team invitation issue $address]
            set code [dict get $credential code]
            set values [dict create public_id [public_id invite] role $role state pending issued_at $now \
                code_hash [dict get $credential digest] expires_at [clock add $now 7 days]]
            set q [persist db_values [persist db_insert team_invites] [dict merge $values [dict create workspace_id $workspace member_id $address]]]
            persist db_execute [persist db_on_conflict $q {workspace_id member_id} $values]
            set location [dict get [team invitation context] url]
            set name [string trim [regsub -all {[^[:alnum:] _'-]} [string range [dict get $scope name] 0 79] { }]]
            email send $address {Workspace invitation} "You have been invited to join the workspace '$name' as [role_label $role].\n\nSign in with this email address at $location and enter $code to join. This code expires in seven days."
            set done invited
        }
        revoke {
            if {![revoke_team_invite $workspace $id]} {return [respond 404 {Pending invitation not found.}]}
            set done revoked
        }
        role - remove {
            set where {public_id = :id AND role <> 'owner' AND active = 1}
            set bindings [dict create workspace $workspace id $id]
            if {$mode eq {remove}} {
                set q [persist db_where [scoped [persist db_select team_memberships] team_memberships] -expr $where]
                set member [lindex [dict get [persist db_execute $q -params $bindings] rows] 0]
                if {$member eq {}} {return [respond 404 {Editable team member not found.}]}
                set values [dict create active 0 removed_at [clock seconds]]
                set done removed
            } else {
                set values [dict create role $role]
                set done updated
            }
            set q [persist db_where [scoped [persist db_values [persist db_update team_memberships] $values] team_memberships] -expr $where]
            if {![dict get [persist db_execute $q -params $bindings] rowcount]} {return [respond 404 {Editable team member not found.}]}
            if {$mode eq {remove}} {
                team_member_changed $workspace [dict get $member person_id] {} 0
                set q [persist db_values [persist db_update team_invites] [dict create state revoked]]
                set q [persist db_where [scoped $q team_invites] -expr {member_id = :member AND state = 'pending'}]
                persist db_execute $q -params [dict create workspace $workspace member [dict get $member member_id]]
            }
        }
    }
    set url [workspace_url $workspace [package_url ttrek-web-team /team] [dict create done $done] {done}]
    if {$done eq {invited}} {append url #invite-queue}
    return [redirect $url]
}

# Resolve a still-pending invite only for its intended recipient.
proc ::app::pending_invite {id member now} {
    set q [persist db_where [persist db_select team_invites] -expr {
        public_id = :id AND member_id = :member AND state = 'pending' AND expires_at > :now
    }]
    set invite [lindex [dict get [persist db_execute $q -params [dict create id $id member $member now $now]] rows] 0]
    if {$invite eq {}} {return {}}
    return [dict merge $invite [team_workspace [dict get $invite workspace_id] $now]]
}

# Ask the invited member to confirm; no GET accepts an invitation.
proc ::app::invite {request params user} {
    set id [dict get $params id]
    if {![regexp {^invite_[A-Za-z0-9]{27}$} $id]} {return [respond 404 {Invitation not found.}]}
    set here "[package_url ttrek-web-team /invite]/[urlencode $id]"
    if {![dict exists $user id]} {return [redirect "[package_url ttrek-web-user /login]?return_to=[urlencode $here]" 302]}
    set now [clock seconds]
    set invite [pending_invite $id [dict get $user id] $now]
    set fields [dict create page_title {S Invitation} signed_in {BOOL 1} csrf [list S [csrf issue]] \
        is_platform_admin [list BOOL [accounts has_permission platform.manage]]]
    if {$invite eq {} || ![dict get $invite available]} {
        dict set fields available {BOOL 0}
        return [package_render invite.jinja $fields]
    }
    dict set fields available {BOOL 1}
    dict set fields workspace_name [list S [dict get $invite name]]
    dict set fields role [list S [role_label [dict get $invite role]]]
    dict set fields action [list S $here]
    return [package_render invite.jinja $fields]
}

# Consume one valid invitation and enroll the current account in the same transaction.
proc ::app::accept_invite {request params user} {
    if {![csrf verify [dict get $request input body csrf]]} {return [respond 403 {Reload the invitation and try again.}]}
    set id [dict get $params id]
    set member [dict get $user id]
    set now [clock seconds]
    set invite [pending_invite $id $member $now]
    if {$invite eq {}} {return [respond 404 {This invitation has expired, was revoked, or is for a different account.}]}
    if {![dict get $invite available]} {return [respond 403 {This workspace cannot accept invitations right now.}]}
    set workspace [dict get $invite workspace_id]
    set q [persist db_values [persist db_update team_invites] [dict create state accepted]]
    set q [persist db_where [scoped $q team_invites] -expr {public_id = :id AND member_id = :member AND state = 'pending' AND expires_at > :now}]
    set result [persist db_execute $q -params [dict create workspace $workspace id $id member $member now $now]]
    if {![dict get $result rowcount]} {return [respond 409 {This invitation is no longer available.}]}
    enroll_workspace $workspace $user [dict get $invite role]
    return [redirect [team_home $workspace]]
}

# The emailed URL can be opened before registration. Only a POST consumes a code.
proc ::app::enter_invitation {request params user} {
    set action [package_url ttrek-web-team /invite]
    if {![dict exists $user id]} {
        return [redirect "[package_url ttrek-web-user /login]?return_to=[urlencode $action]" 302]
    }
    set fields [dict create page_title {S {Join a workspace}} signed_in {BOOL 1} csrf [list S [csrf issue]] action [list S $action]]
    return [package_render invite-code.jinja $fields]
}

proc ::app::redeem_invitation {request params user} {
    set body [dict get $request input body]
    if {![csrf verify [dict get $body csrf]]} {return [respond 403 {Reload the invitation form and try again.}]}
    if {![dict get [team invitation context] verified]} {return [respond 403 {Verify your email address before joining a workspace.}]}
    set digest [team invitation digest [dict get $body code]]
    set invalid {This invitation is unavailable for this account. Check the code and the address it was sent to.}
    if {$digest eq {}} {return [respond 404 $invalid]}
    set now [clock seconds]
    set where {code_hash = :digest AND state = 'pending' AND expires_at > :now}
    set params [dict create digest $digest now $now]
    set q [persist db_where [persist db_select team_invites] -expr $where]
    set invite [lindex [dict get [persist db_execute $q -params $params] rows] 0]
    if {$invite eq {}} {return [respond 404 $invalid]}
    set workspace [dict get $invite workspace_id]
    set existing [membership $workspace [dict get $user id]]
    if {$existing ne {} && ![dict get $existing active] && [dict getdef $existing removed_at 0] >= [dict get $invite issued_at]} {
        return [respond 404 $invalid]
    }
    if {![dict get [team_workspace $workspace $now] available]} {return [respond 403 {This workspace cannot accept invitations right now.}]}
    set q [persist db_values [persist db_update team_invites] {state accepted}]
    set q [persist db_where [scoped $q team_invites] -expr $where]
    dict set params workspace $workspace
    if {![dict get [persist db_execute $q -params $params] rowcount]} {return [respond 404 $invalid]}
    enroll_workspace $workspace $user [dict get $invite role]
    return [redirect [team_home $workspace]]
}

# Apply the same owner/member policy as the corresponding workspace routes.
proc ::app::team_command {request user operation workspace {page 1}} {
    dict set request input query team $workspace
    if {$operation eq "membership"} {
        set scope [workspace_scope $request $user]
        if {$scope eq {} || [dict get $scope workspace_id] ne $workspace} {throw {TTREK DATA 403} "Workspace access required."}
        return [dict filter $scope key workspace_id role person_id]
    }
    set scope [owner_scope $request $user]
    if {$scope eq {} || [dict get $scope workspace_id] ne $workspace} {throw {TTREK DATA 403} "Workspace owner access required."}
    if {![string is integer -strict $page] || $page < 1 || $page > 10000} {throw {TTREK DATA 422} "Invalid roster page."}
    set q [persist db_offset [persist db_limit [team_roster_query] 20] [expr {($page-1)*20}]]
    return [dict get [persist db_execute $q -params [dict create workspace $workspace]] rows]
}
