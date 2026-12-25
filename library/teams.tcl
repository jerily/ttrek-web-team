# Find a team's membership by the authenticated or invited account identifier.
proc ::app::membership {workspace member} {
    set q [persist db_where [scoped [persist db_select team_memberships] team_memberships] -expr {member_id = :member}]
    return [lindex [dict get [persist db_execute $q -params [dict create workspace $workspace member $member]] rows] 0]
}

# Rejoining reactivates the same membership, including its workspace name and ticket assignments.
proc ::app::enroll_workspace {workspace user role} {
    set values [dict create public_id [public_id membership] workspace_id $workspace member_id [dict get $user id] role $role]
    set q [persist db_values [persist db_insert team_memberships] $values]
    set result [persist db_execute [persist db_on_conflict $q {workspace_id member_id} {}]]
    if {![dict get $result rowcount]} {
        set q [persist db_values [persist db_update team_memberships] [dict create role $role active 1]]
        set q [persist db_where [scoped $q team_memberships] -expr {member_id = :member AND active = 0 AND role <> 'owner'}]
        persist db_execute $q -params [dict create workspace $workspace member [dict get $user id]]
    }
}

# The account service exposes the public profile label. Overrides belong to the membership.
proc ::app::team_display_name {member override} {
    if {$override ne {}} {return $override}
    if {$member eq {}} {return {}}
    return [dict get [accounts public_display_names [list $member]] $member]
}

# Resolve a page of profile defaults in one host call, preserving workspace overrides.
proc ::app::team_member_names {rows} {
    set ids {}
    foreach row $rows {
        if {[dict get $row display_name] eq {}} {lappend ids [dict get $row member_id]}
    }
    set names {}
    set ids [lsort -unique $ids]
    for {set offset 0} {$offset < [llength $ids]} {incr offset 100} {
        set names [dict merge $names [accounts public_display_names [lrange $ids $offset [expr {$offset + 99}]]]]
    }
    foreach row $rows {
        if {[dict get $row display_name] ne {}} {dict set names [dict get $row member_id] [dict get $row display_name]}
    }
    return $names
}

proc ::app::team_roster {workspace page} {
    set q [persist db_where [scoped [persist db_select team_memberships] team_memberships] -expr {active = 1}]
    set q [persist db_order_by $q -expr {(role = 'owner') DESC, id ASC}]
    set q [persist db_offset [persist db_limit $q 21] [expr {($page - 1) * 20}]]
    set members {}
    set rows [dict get [persist db_execute $q -params [dict create workspace $workspace]] rows]
    set names [team_member_names $rows]
    foreach row $rows {
        set entry [dict filter $row key public_id role]
        dict set entry name [dict get $names [dict get $row member_id]]
        lappend members $entry
    }
    return $members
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
    team_management $request $user team.jinja
}

proc ::app::team_management {request user template} {
    set scope [owner_scope $request $user]
    if {$scope eq {}} {return [owner_denied $request $user]}
    set workspace [dict get $scope workspace_id]
    set input [dict getdef $request input query {}]
    set page [dict getdef $input page 1]
    set invite_page [dict getdef $input invite_page 1]
    set rows [team_roster $workspace $page]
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
        set fields [string_fields $row {public_id email}]
        dict set fields role [list S [role_label [dict get $row role]]]
        dict set fields expires [list S [day_label [clock format [dict get $row expires_at] -format %Y-%m-%d]]]
        lappend invitations [list M $fields]
    }
    set invite_pager [team_pager $workspace $input invite_page $invite_page [expr {[llength $rows] > 20}]]
    set notices {invited invitation_email_queued updated member_access_updated removed member_removed revoked invitation_revoked}
    set fields [page_fields $user $scope team [package_text ttrek-web-team team_members]]
    dict set fields csrf [list S [csrf issue]]
    set options {}
    dict for {key label} [team_roles] {
        lappend options [list M [dict create id [list S $key] label [list S $label]]]
    }
    dict set fields mail_enabled [list BOOL [dict exists $::app::mount_paths ttrek-web-mail-sender]]
    if {[dict exists $::app::mount_paths ttrek-web-mail-sender] && ![dict get [team invitation context] profile_complete]} {
        set target [workspace_url $workspace [package_url ttrek-web-team /team]]
        dict set fields profile_url [list S [team_profile_url $target]]
    }
    dict set fields roles [list L $options]
    dict set fields members [list L $members]
    dict set fields invitations [list L $invitations]
    set done [dict getdef $input done {}]
    if {[dict exists $notices $done]} {dict set fields notice [list S [package_text ttrek-web-team [dict get $notices $done]]]}
    dict set fields console_view [list BOOL [expr {$template ne "team.jinja"}]]
    dict set fields member_pager $member_pager
    dict set fields invite_pager $invite_pager
    return [package_render ttrek-web-team $template $fields]
}

# Revoke a pending invitation within its authorized workspace.
proc ::app::revoke_team_invite {workspace id} {
    set q [persist db_values [persist db_update team_invites] [dict create state revoked]]
    set q [persist db_where [scoped $q team_invites] -expr {public_id = :id AND state = 'pending'}]
    return [dict get [persist db_execute $q -params [dict create workspace $workspace id $id]] rowcount]
}

# The host supplies the credential command and the request-scoped mail sender.
proc ::app::issue_team_invitation {address {name {}} {role {}}} {
    if {![llength [info commands ::email]]} {throw {TTREK DATA 403} [package_text ttrek-web-team email_invitations_are_unavailable]}
    set address [string tolower [string trim $address]]
    set credential [invitation issue $address]
    set fields [list %location% [dict get [invitation context] url] %code% [dict get $credential code]]
    set key invitation_email_body
    if {$role ne {}} {
        set key you_have_been_invited_to_join_the_workspace_name
        lappend fields %name% $name %role% $role
    }
    email send $address [package_text ttrek-web-team workspace_invitation_2] [package_text ttrek-web-team $key $fields]
    return $credential
}

# Create invitations and update access; no submitted mode can grant or remove ownership.
proc ::app::manage_team {request params user} {
    set scope [owner_scope $request $user]
    if {$scope eq {}} {return [owner_denied $request $user]}
    set body [dict get $request input body]
    if {![csrf verify [dict get $body csrf]]} {return [respond 403 [package_text ttrek-web-team reload_team_members_and_try_again]]}
    set workspace [dict get $scope workspace_id]
    set mode [dict get $body mode]
    set id [dict getdef $body entry_id {}]
    set role [dict getdef $body role {}]
    if {$mode in {invite role} && ($role eq {owner} || ![dict exists [team_roles] $role])} {return [respond 422 [package_text ttrek-web-team choose_an_assignable_team_role]]}
    switch -- $mode {
        invite {
            set address [string tolower [string trim [dict getdef $body email {}]]]
            if {[string length $address] > 254 || ![regexp {^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$} $address]} {
                return [respond 422 [package_text ttrek-web-team enter_a_valid_email_address]]
            }
            if {![dict exists $::app::mount_paths ttrek-web-mail-sender]} {return [respond 409 [package_text ttrek-web-team email_invitations_are_unavailable]]}
            if {![dict get [team invitation context] profile_complete]} {
                return [redirect [team_profile_url [workspace_url $workspace [package_url ttrek-web-team /team]]]]
            }
            set now [clock seconds]
            set q [persist db_select team_invites -expr {email, issued_at}]
            set q [persist db_where [scoped $q team_invites] -expr {issued_at > :since}]
            set recent [dict get [persist db_execute $q -params [list workspace $workspace since [expr {$now - 3600}]]] rows]
            foreach row $recent {
                if {[dict get $row email] eq $address && [dict get $row issued_at] > $now - 60} {
                    return [respond 409 [package_text ttrek-web-team wait_a_minute_before_sending_another_code]]
                }
            }
            if {[llength $recent] >= 20} {return [respond 409 [package_text ttrek-web-team the_invitation_limit_for_this_workspace_has_been_reached]]}
            set name [string trim [regsub -all {[^[:alnum:] _'-]} [string range [dict get $scope name] 0 79] { }]]
            set credential [issue_team_invitation $address $name [role_label $role]]
            set values [dict create public_id [public_id invite] role $role state pending issued_at $now \
                code_hash [dict get $credential digest] expires_at [clock add $now 7 days]]
            set q [persist db_values [persist db_insert team_invites] [dict merge $values [dict create workspace_id $workspace email $address]]]
            persist db_execute [persist db_on_conflict $q {workspace_id email} $values]
            set done invited
        }
        revoke {
            if {![revoke_team_invite $workspace $id]} {return [respond 404 [package_text ttrek-web-team pending_invitation_not_found]]}
            set done revoked
        }
        role - remove {
            set where {public_id = :id AND active = 1 AND role <> 'owner'}
            if {$mode eq "role"} {
                set values [dict create role $role]
                set done updated
            } else {
                set values [dict create active 0 removed_at [clock seconds]]
                set done removed
            }
            set q [persist db_where [scoped [persist db_values [persist db_update team_memberships] $values] team_memberships] -expr $where]
            if {![dict get [persist db_execute $q -params [dict create workspace $workspace id $id]] rowcount]} {
                return [respond 404 [package_text ttrek-web-team editable_team_member_not_found]]
            }
        }
    }
    set url [workspace_url $workspace [package_url ttrek-web-team /team] [dict create done $done] {done}]
    if {$done eq {invited}} {append url #invite-queue}
    return [redirect $url]
}

proc ::app::team_profile_url {target} {
    return "[package_url ttrek-web-user /profile]?return_to=[urlencode $target]"
}

# The account form owns all private fields. GET only displays the code or final review.
proc ::app::enter_invitation {request params user} {
    set action [package_url ttrek-web-team /invite]
    if {![dict exists $user id]} {
        return [redirect "[package_url ttrek-web-user /login]?return_to=[urlencode $action]" 302]
    }
    if {[dict exists $request input query join]} {
        return [invitation_step $user review [dict get $request input query join]]
    }
    return [invitation_form {}]
}

proc ::app::invitation_form {fields} {
    dict set fields page_title [list S [package_text ttrek-web-team join_a_workspace]]
    dict set fields signed_in {BOOL 1}
    dict set fields csrf [list S [csrf issue]]
    dict set fields action [list S [package_url ttrek-web-team /invite]]
    return [package_render ttrek-web-team invite-code.jinja $fields]
}

proc ::app::redeem_invitation {request params user} {
    set body [dict get $request input body]
    if {![csrf verify [dict get $body csrf]]} {return [respond 403 [package_text ttrek-web-team reload_the_invitation_form_and_try_again]]}
    if {[dict exists $body code] == [dict exists $body join]} {
        return [respond 400 [package_text ttrek-web-team reload_the_invitation_form_and_try_again]]
    }
    if {[dict exists $body code]} {return [invitation_step $user check [dict get $body code]]}
    return [invitation_step $user join [dict get $body join]]
}

# Recheck the invitation and workspace after profile editing and on the final POST.
proc ::app::invitation_step {user step value} {
    if {![dict get [team invitation context] verified]} {return [respond 403 [package_text ttrek-web-team verify_your_email_address_before_joining_a_workspace]]}
    if {$step eq "check"} {
        set digest [team invitation digest $value]
    } else {
        set digest [team invitation resume $value]
    }
    set invalid [package_text ttrek-web-team this_invitation_is_unavailable_for_this_account_check_the]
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
    set details [team_workspace $workspace $now]
    if {![dict get $details available]} {return [respond 403 [package_text ttrek-web-team this_workspace_cannot_accept_invitations_right_now]]}
    switch -- $step {
        check {return [redirect [team_profile_url [team invitation prepare $value]]]}
        review {
            return [invitation_form [dict create join [list S $value] workspace_name [list S [dict get $details name]] \
                role [list S [role_label [dict get $invite role]]]]]
        }
        join {}
        default {error "Unknown invitation step"}
    }
    set q [persist db_values [persist db_update team_invites] {state accepted}]
    set q [persist db_where [scoped $q team_invites] -expr $where]
    dict set params workspace $workspace
    if {![dict get [persist db_execute $q -params $params] rowcount]} {return [respond 404 $invalid]}
    enroll_workspace $workspace $user [dict get $invite role]
    return [redirect [team_home $workspace]]
}

# Apply the same owner/member policy as the corresponding workspace routes.
proc ::app::team_command {request user operation workspace {argument 1}} {
    if {$operation eq "issue_invitation"} {tailcall issue_team_invitation $workspace}
    dict set request input query team $workspace
    if {$operation in {membership group}} {
        set scope [workspace_scope $request $user]
        if {$scope eq {} || [dict get $scope workspace_id] ne $workspace} {throw {TTREK DATA 403} [package_text ttrek-web-team workspace_access_required]}
        return [dict filter $scope key workspace_id role membership_id]
    }
    set scope [owner_scope $request $user]
    if {$scope eq {} || [dict get $scope workspace_id] ne $workspace} {throw {TTREK DATA 403} [package_text ttrek-web-team workspace_owner_access_required]}
    if {$operation in {create-group link-group unlink-group}} {
        if {[dict get $request method] ne "POST"} {throw {TTREK DATA 403} "A workspace owner POST is required."}
        return
    }
    set page $argument
    if {![string is integer -strict $page] || $page < 1 || $page > 10000} {throw {TTREK DATA 422} [package_text ttrek-web-team invalid_roster_page]}
    return [lmap row [lrange [team_roster $workspace $page] 0 19] {dict filter $row key public_id name role}]
}
