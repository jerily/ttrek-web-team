package require twebserver
package require thashlib
namespace eval ::ttrek::web::team {}

# The host binds one member service for invitations and account groups.
proc ::ttrek::web::team::member_service {origin user token store tables writable operation args} {
    set uid [dict get $user id]
    if {$operation eq "profile_complete"} {
        return [::ttrek::web::user::profile_name_complete $store $uid]
    }
    if {$operation in {confirm_profile resume_profile}} {
        if {![dict getdef $user email_verified 0]} {return {}}
        set address [::ttrek::web::user::email_key $store [dict get $user email]]
        set target [lindex $args 0]
        if {$operation eq "confirm_profile"} {
            if {!$writable} {throw {TTREK DATA 403} "A writable request is required."}
            ::ttrek::web::user::request_profile_confirmation $store $token $uid $target \
                [dict create address $address digest [lindex $args 1]]
            return
        }
        set data [::ttrek::web::user::confirmed_profile_data $store $token $uid $target]
        if {[dict getdef $data address {}] ne $address} {return {}}
        return [dict get $data digest]
    }
    if {$operation ne "invitation"} {
        tailcall group_command $store $tables $uid $writable $operation {*}$args
    }
    set email {}
    if {[dict getdef $user email_verified 0]} {set email [string tolower [string trim [dict get $user email]]]}
    return [dict create origin $origin email $email]
}

proc ::ttrek::web::team::safe_interp_invitation {prefix member services operation args} {
    if {$member eq {} || ![dict exists $services default]} {error "Sign in to use an invitation."}
    set service [dict get $services default]
    set context [{*}$service invitation]
    set address [dict get $context email]
    set path "[string trimright $prefix /]/invite"
    switch -- $operation {
        context {
            if {[llength $args]} {error "Expected invitation context"}
            return [dict create verified [expr {$address ne {}}] url "[string trimright [dict get $context origin] /]$path" \
                profile_complete [{*}$service profile_complete]]
        }
        issue {
            if {[llength $args] != 1} {error "Expected invitation issue email"}
            if {![{*}$service profile_complete]} {throw {TTREK DATA 403} "Complete your account profile before inviting teammates."}
            set recipient [string tolower [string trim [lindex $args 0]]]
            set hex [string toupper [binary encode hex [::twebserver::random_bytes 6]]]
            return [dict create code [join [regexp -all -inline {.{4}} $hex] -] digest [::thashlib::sha256 -hex [list $recipient $hex]]]
        }
        digest - prepare {
            set code [string toupper [string map [list - {} { } {}] [lindex $args 0]]]
            if {$address eq {} || [llength $args] != 1 || ![regexp {^[0-9A-F]{12}$} $code]} {return {}}
            set digest [::thashlib::sha256 -hex [list $address $code]]
            if {$operation eq "digest"} {return $digest}
            # Keep the code and digest out of the account URL and browser history.
            set target "$path?join=[binary encode hex [::twebserver::random_bytes 16]]"
            {*}$service confirm_profile $target $digest
            return $target
        }
        resume {
            if {[llength $args] != 1 || ![regexp {^[0-9a-f]{32}$} [lindex $args 0]]} {return {}}
            return [{*}$service resume_profile "$path?join=[lindex $args 0]"]
        }
        default {error "Unknown invitation operation"}
    }
}

proc ::ttrek::web::team::safe_interp_team_sample {prefix writable operation args} {
    if {$operation eq "invitation"} {return [dict create origin https://example.invalid email member@example.invalid]}
    if {$operation eq "profile_complete"} {return true}
    if {$operation eq "resume_profile"} {return {}}
    if {$operation eq "group"} {return {}}
    if {!$writable} {throw {TTREK DATA 403} "A writable request is required."}
    switch -- $operation {
        confirm_profile {return}
        create-group {return workspace_sample}
        link-group {return [lindex $args 1]}
        unlink-group {return {}}
    }
}
# Route packages use the safe app's own policy callbacks and persistence broker.
proc ::ttrek::web::team::safe_interp_team {prefix member services operation args} {
    if {$operation eq "invitation"} {
        if {[lindex $args 0] eq "issue" && [dict exists $services workspace]} {
            if {$member eq {} || ![dict exists $services invitation]} {throw {TTREK DATA 403} "Sign in to use an invitation."}
            if {[llength $args] != 2} {throw {TTREK DATA 422} "Expected team invitation issue email."}
            tailcall {*}[dict get $services workspace] issue_invitation [lindex $args 1]
        }
        if {[dict exists $services invitation]} {tailcall {*}[dict get $services invitation] {*}$args}
        tailcall safe_interp_invitation $prefix $member $services {*}$args
    }
    switch -- $operation {
        membership - group - create-group - unlink-group {set valid [expr {[llength $args] == 1}]}
        link-group {
            set valid [expr {[llength $args] == 2 && [regexp {^[a-z][a-z0-9_-]{0,63}$} [lindex $args 1]]}]
        }
        roster {set valid [expr {[llength $args] in {1 2}}]}
        default {throw {TTREK DATA 422} "Unknown team operation."}
    }
    if {!$valid} {throw {TTREK DATA 422} "Invalid arguments for team $operation."}
    if {$member eq {}} {throw {TTREK DATA 403} "Team access required."}
    if {[dict exists $services workspace]} {
        # Check the app's workspace policy before forwarding group operations
        # to the authenticated host service, which checks the roster itself.
        set result [{*}[dict get $services workspace] $operation {*}$args]
        if {$operation in {membership roster}} {return $result}
    }
    if {![dict exists $services default]} {throw {TTREK DATA 403} "Team access required."}
    tailcall {*}[dict get $services default] $operation {*}$args
}
package provide ttrek-web-team::handler 1.4
