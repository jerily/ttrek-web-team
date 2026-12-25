# Trusted package code. The roster and both group tables share the app's
# normal schema, including the host's physical prefix where applicable.
package require tpersist 0.1.17
package require ksuid
namespace eval ::ttrek::web::team {namespace import ::tpersist::db_*}

proc ::ttrek::web::team::tables {db {prefix {}} {schema {}}} {
    set tables {}
    foreach {key name} {
        roster team_memberships
        links team_workspace_group_links
        members team_workspace_group_members
    } {
        set ref [::tpersist::_prefixedTable $name [db_dialect $db] $prefix]
        if {$schema ne {}} {dict set ref schema $schema}
        dict set tables $key $ref
    }
    return $tables
}

# User supplies a tenant-scoped predicate for the selected accounts or group.
proc ::ttrek::web::team::membership_provider {tables operation args} {
    switch -- $operation {
        select {
            return [db_where [db_select [dict get $tables members] -columns {uid group_name}] [lindex $args 0]]
        }
        remove {
            lassign $args db scope
            foreach key {members links} {
                db_execute $db [db_where [db_delete [dict get $tables $key]] $scope]
            }
        }
        default {error "Unknown membership provider operation"}
    }
}

# The host binds the authenticated account and enables mutations only on a
# writable request. Always check actual roster ownership inside the transaction.
proc ::ttrek::web::team::group_command {store tables actor writable operation workspace args} {
    if {$actor eq {}} {throw {TTREK DATA 403} "Team access required."}
    if {$workspace eq {} || [string length $workspace] > 64} {throw {TTREK DATA 422} "Expected a workspace ID."}
    if {$operation eq "group"} {return [workspace_group $store $tables $actor $workspace]}
    if {!$writable} {throw {TTREK DATA 403} "A writable request is required."}
    switch -- $operation {
        create-group {return [create_workspace_group $store $tables $actor $workspace]}
        link-group {
            set group [lindex $args 0]
            if {[llength $args] != 1 || ![regexp {^[a-z][a-z0-9_-]{0,63}$} $group]} {
                throw {TTREK DATA 422} "Expected a group name."
            }
        }
        unlink-group {set group {}}
        default {throw {TTREK DATA 422} "Unknown team group operation."}
    }
    return [set_workspace_group $store $tables $actor $workspace $group]
}

# The host supplies the roster relation on the same connection as the account
# store. Only the workspace and account identifiers come from the request.
proc ::ttrek::web::team::workspace_group {store tables uid workspace} {
    set member [::ttrek::web::user::one $store [dict get $tables members] [dict create workspace_id $workspace uid $uid]]
    return [dict getdef $member group_name {}]
}

proc ::ttrek::web::team::require_workspace_owner {db roster actor workspace} {
    set q [db_where [db_select $roster -columns member_id] -expr {workspace_id = :workspace AND member_id = :actor AND active = 1 AND role = 'owner'}]
    if {![llength [dict get [db_execute $db $q -params [dict create workspace $workspace actor $actor]] rows]]} {
        throw {TTREK DATA 403} "Workspace ownership is required."
    }
}

# Create a fresh group without application grants, or return the existing link.
proc ::ttrek::web::team::create_workspace_group {store tables actor workspace} {
    set db [dict get $store -connection]
    db_transaction $db {
        ::ttrek::web::user::lock_access $store
        require_workspace_owner $db [dict get $tables roster] $actor $workspace
        set key [dict create workspace_id $workspace]
        set link [::ttrek::web::user::one $store [dict get $tables links] $key]
        if {$link ne {}} {return [dict get $link group_name]}
        set group workspace_[string tolower [::ksuid::generate_ksuid]]
        ::ttrek::web::user::create_empty_group $store $group
        ::ttrek::web::user::insert $store [dict get $tables links] [dict merge $key [dict create group_name $group]]
        refresh_workspace_members $store $tables
        set group
    }
}

proc ::ttrek::web::team::set_workspace_group {store tables actor workspace group} {
    set db [dict get $store -connection]
    db_transaction $db {
        ::ttrek::web::user::lock_access $store
        require_workspace_owner $db [dict get $tables roster] $actor $workspace
        if {![::ttrek::web::user::has_permission $store $actor groups.manage]} {throw {TTREK DATA 403} "Group changes require groups.manage."}
        if {$group ne {} && ($group eq "admin" || $group ni [::ttrek::web::user::groups $store $actor])} {
            throw {TTREK DATA 403} "Choose an assignable group you belong to."
        }
        set key [dict create workspace_id $workspace]
        ::ttrek::web::user::remove $store [dict get $tables links] $key
        if {$group ne {}} {::ttrek::web::user::insert $store [dict get $tables links] [dict merge $key [dict create group_name $group]]}
        refresh_workspace_members $store $tables
    }
    return $group
}

# Callers hold the tenant access lock for the entire transaction. Only keys
# for revoked grants need to leave the database.
proc ::ttrek::web::team::refresh_workspace_members {store tables} {
    set db [dict get $store -connection]
    set params [dict create tenant [dict get $store -tenant]]
    set links [dict replace [dict get $tables links] alias l]
    set members [dict replace [dict get $tables members] alias w]
    set roster [dict replace [dict get $tables roster] alias r]

    # Revoke missing links, replaced groups and inactive or removed members.
    set stale [db_select $members -expr {w.workspace_id, w.uid}]
    set stale [db_join $stale $links -expr {
        l.tenant = w.tenant AND l.workspace_id = w.workspace_id AND l.group_name = w.group_name} -type left]
    set stale [db_join $stale $roster -expr {
        r.workspace_id = w.workspace_id AND r.member_id = w.uid AND r.active = 1} -type left]
    set stale [db_where $stale -expr {w.tenant = :tenant AND (l.workspace_id IS NULL OR r.member_id IS NULL)}]
    set revoked {}
    db_foreach_row $db row $stale -params $params {
        dict lappend revoked [dict get $row workspace_id] [dict get $row uid]
    }
    # Bound the number of parameters when a whole workspace loses its link.
    set batchSize 500
    dict for {workspace ids} $revoked {
        set scope [::ttrek::web::user::predicate $store [dict create workspace_id $workspace]]
        set delete [db_where [db_delete [dict get $tables members]] $scope]
        for {set i 0} {$i < [llength $ids]} {incr i $batchSize} {
            set batch [lrange $ids $i [expr {$i + $batchSize - 1}]]
            set values [lmap uid $batch {db_value $uid -type text}]
            db_execute $db [db_where $delete [db_in [db_col uid] $values]]
        }
    }

    set missing [db_select $links -expr {l.tenant, l.workspace_id, r.member_id, l.group_name}]
    set missing [db_join $missing $roster -expr {r.workspace_id = l.workspace_id AND r.active = 1}]
    set missing [db_join $missing $members -expr {
        w.tenant = l.tenant AND w.workspace_id = l.workspace_id AND w.uid = r.member_id} -type left]
    set missing [db_where $missing -expr {l.tenant = :tenant AND w.uid IS NULL}]
    db_execute $db [db_insert_select [db_insert [dict get $tables members]] \
        {tenant workspace_id uid group_name} $missing] -params $params
}

# Wrap actual roster writes, including writes from an app's own membership
# handler. The roster and its account grants commit or roll back together.
proc ::ttrek::web::team::workspace_persist {store tables broker operation args} {
    set target {}
    if {$operation eq "db_increment"} {
        set target [lindex $args 0]
    } elseif {$operation eq "db_execute"} {
        set stmt [lindex $args 0]
        if {[dict getdef $stmt kind {}] in {insert update delete}} {
            set target [dict getdef $stmt table name {}]
        }
    }
    if {$target in {team_workspace_group_links team_workspace_group_members}} {
        throw {TTREK DATA 403} "Use the team command to change workspace groups."
    }
    if {$target ne "team_memberships"} {tailcall {*}$broker $operation {*}$args}
    db_transaction [dict get $store -connection] {
        ::ttrek::web::user::lock_access $store
        set result [{*}$broker $operation {*}$args]
        refresh_workspace_members $store $tables
        set result
    }
}
