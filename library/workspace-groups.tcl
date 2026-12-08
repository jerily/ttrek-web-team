# Page by the owner's memberships and apply the app policy to each candidate.
proc ::app::workspace_groups_widget {request params user} {
    set page [dict getdef $request input query page 1]
    set q [persist db_select team_memberships -columns workspace_id]
    set q [persist db_where $q -expr {member_id = :member AND active = 1 AND role = 'owner'}]
    set q [persist db_offset [persist db_limit [persist db_order_by $q -expr {team_memberships.id ASC}] 11] [expr {($page - 1) * 10}]]
    set candidates [dict get [persist db_execute $q -params [dict create member [dict get $user id]]] rows]
    set rows {}
    foreach row [lrange $candidates 0 9] {
        set id [dict get $row workspace_id]
        dict set request input query team $id
        set scope [owner_scope $request $user]
        if {[dict getdef $scope workspace_id {}] ne $id} continue
        lappend rows [list M [dict create id [list S $id] name [list S [dict getdef $scope name $id]] \
            group_name [list S [accounts workspace_group $id]]]]
    }
    set groups [lsearch -all -inline -not -exact [accounts groups] admin]
    set fields [dict create workspaces [list L $rows] groups [list L [lmap name $groups {list S $name}]] \
        action [list S [package_url ttrek-web-team /settings/workspace-groups]] csrf [list S [csrf issue]] \
        page [list N $page] previous [list N [expr {$page - 1}]] next [list N [expr {[llength $candidates] > 10 && $page < 10000 ? $page + 1 : 0}]]]
    package_render ttrek-web-team workspace-groups.jinja $fields
}

proc ::app::save_workspace_group {request params user} {
    set body [dict get $request input body]
    if {![csrf verify [dict get $body csrf]]} {return [respond 403 [package_text ttrek-web-team reload_team_members_and_try_again]]}
    set workspace [dict get $body team]
    try {
        if {[dict get $body mode] eq "unlink"} {
            team unlink-group $workspace
        } else {
            team link-group $workspace [dict getdef $body group_name {}]
        }
    } trap {TTREK DATA 403} {message} {return [respond 403 $message]}
    set url [package_url ttrek-web-team /settings/workspace-groups]
    if {[dict exists $::app::mount_paths ttrek-web-admin-console@admin]} {
        set url [package_url ttrek-web-admin-console@admin /widgets/team/workspace_groups]
    }
    return [redirect [query_url $url $body {page}]]
}
