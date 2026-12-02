namespace eval ::app {}

# Convert ordinary record fields into typed strings for a template.
proc ::app::string_fields {values keys} {
    set fields {}
    foreach key $keys {
        dict set fields $key [list S [dict getdef $values $key {}]]
    }
    return $fields
}

# Show up to two initials without relying on profile photos.
proc ::app::initials {name} {
    set mark {}
    foreach word [lrange [regexp -all -inline {\S+} $name] 0 1] {
        append mark [string index $word 0]
    }
    return [string toupper $mark]
}

# Verify a canonical date or datetime, returning its UTC epoch.
proc ::app::date_seconds {value format} {
    if {[catch {clock scan $value -format $format} seconds] ||
        [clock format $seconds -format $format] ne $value} {
        error {Invalid UTC date or time}
    }
    return $seconds
}

# Format an ISO date as a short calendar label.
proc ::app::day_label {iso} {
    scan $iso %d-%d-%d year month day
    set months {jan feb mar apr may jun jul aug sep oct nov dec}
    set label [package_text ttrek-web-team [lindex $months [expr {$month - 1}]]]
    return [package_text ttrek-web-team month_day_year [list %month% $label %day% $day %year% $year]]
}

# Assemble a local URL from named, encoded query values.
proc ::app::query_url {path values keys} {
    set parts {}
    foreach key $keys {
        set value [dict getdef $values $key {}]
        if {$value ne {}} {lappend parts "$key=[urlencode $value]"}
    }
    if {[llength $parts]} {append path ? [join $parts &]}
    return $path
}

# Carry the authorized workspace across links, redirects and form actions.
proc ::app::workspace_url {workspace path {values {}} {keys {}}} {
    dict set values team $workspace
    return [query_url $path $values [linsert $keys 0 team]]
}

# Bind all reads and writes on work records to the workspace that authorized the request.
proc ::app::scoped {q table} {
    return [persist db_where $q -expr "$table.workspace_id = :workspace"]
}

# Routes, template links and redirects use the same trusted installation prefixes.
proc ::app::package_url {package path} {
    return "[string trimright [dict get $::app::mount_paths $package] /]$path"
}

proc ::app::package_fields {package} {
    variable packageFields
    if {![info exists packageFields($package)]} {set packageFields($package) [package_copy $package]}
    return $packageFields($package)
}

proc ::app::package_text {package key {tokens {}}} {
    variable packageLabels
    if {![info exists packageLabels($package)]} {set packageLabels($package) [package_copy $package labels]}
    string map $tokens [lindex [dict get $packageLabels($package) $key] 1]
}

proc ::app::package_render {package template fields args} {
    set source [package_fields $package]
    set fields [dict merge [dict filter $source key locale package_widgets] $fields]
    if {$package ne "ttrek-web-team"} {
        set team [package_fields ttrek-web-team]
        dict set fields package_widgets [list M [dict merge [lindex [dict get $team package_widgets] 1] [lindex [dict get $source package_widgets] 1]]]
    }
    foreach {key name} {team_prefix ttrek-web-team tracker_prefix ttrek-web-ticket-tracker account_prefix ttrek-web-user} {
        dict set fields $key [list S [string trimright [dict getdef $::app::mount_paths $name /] /]]
    }
    dict set fields workspace_home [list S [workspace_home]]
    return [render $template $fields {*}$args]
}

proc ::app::workspace_home {} {return /}
proc ::app::team_roles {} {return [dict create member [role_label member] viewer [role_label viewer]]}
proc ::app::role_label {role} {
    if {$role in {owner member viewer technician administrator}} {return [package_text ttrek-web-team $role]}
    return [string totitle $role]
}
proc ::app::team_home {workspace} {return [workspace_url $workspace [workspace_home]]}
proc ::app::team_workspace {workspace now} {return [dict create name $workspace available 1]}
proc ::app::team_member_changed {workspace person user active} {return}

proc ::app::team_roster_query {} {
    set q [persist db_select team_memberships -expr {public_id, role, member_id AS name}]
    return [persist db_order_by [persist db_where [scoped $q team_memberships] -expr {active = 1}] -expr {id ASC}]
}

proc ::app::workspace_scope {request user} {
    set workspace [dict getdef $request input query team {}]
    if {$workspace eq {} || ![dict exists $user id]} {return {}}
    set row [membership $workspace [dict get $user id]]
    if {![dict getdef $row active 0]} {return {}}
    set details [team_workspace $workspace [clock seconds]]
    if {![dict get $details available]} {return {}}
    return [dict merge $row [dict create name [dict get $details name]]]
}

proc ::app::owner_scope {request user} {
    set scope [workspace_scope $request $user]
    if {[dict getdef $scope role {}] eq "owner"} {return $scope}
    return {}
}
proc ::app::workspace_denied {request user} {return [respond 403 [package_text ttrek-web-team workspace_access_required]]}
proc ::app::owner_denied {request user} {return [respond 403 [package_text ttrek-web-team workspace_owner_access_required]]}
proc ::app::can_edit {scope} {expr {[dict get $scope role] in {owner member technician administrator}}}

proc ::app::page_fields {user scope page title} {
    set workspace [dict get $scope workspace_id]
    set query [workspace_url $workspace {}]
    return [dict create page [list S $page] page_title [list S $title] signed_in {BOOL 1} \
        workspace_name [list S [dict get $scope name]] team_id [list S $workspace] team_query [list S $query] \
        team_suffix [list S [string map {? &} $query]] is_owner [list BOOL [expr {[dict get $scope role] eq "owner"}]] \
        admin_prefix [list S [expr {$workspace eq "legacy" ? "/admin" : "/team"}]] \
        is_legacy [list BOOL [expr {$workspace eq "legacy"}]] can_edit [list BOOL [can_edit $scope]] \
        is_admin [list BOOL [expr {[dict get $scope role] in {owner administrator}}]]]
}
