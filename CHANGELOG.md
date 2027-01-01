# CHANGELOG

### 0.3.0
* Redmine 7 support (7.0-stable-GEOxyz, Rails 8.1).
* Search (`/search`, `/search.json`) no longer shows the description of an
  issue the user may not open, and no longer finds such an issue through a word
  of its description; it stays findable by its subject, notes, custom fields
  and attachments.
* The activity stream (project and global, HTML and Atom) no longer shows the
  description of a new issue the user may not open; the event itself stays.
* The activity stream no longer shows the notes of an issue the user may not
  open; the update event itself stays.
* Issue notification mails (new issue, update) leave the description, the notes
  and the attachment names out for a recipient who may not open the issue; the
  mail is still sent.
* The diff of a change in the history, quoting the issue or a note in a reply and
  editing a note follow the issue page: they answer 403 to users who may not open
  the issue.
* An assignee opens their issues from the lists also where
  redmine_issue_field_visibility hides the assignee from them.
* Copying an issue (`/projects/:id/issues/:copy_from/copy` and the create that
  follows, and the copy of bulk edit) is refused (403) when the user may not
  open the source issue: the copy form is filled with its description.
* Bulk edit and the context menu refuse (403) assigning an issue the user may
  not open to themselves or to a group of theirs: as assignee they could then
  open it. Other changes that would open such an issue are refused the same way;
  the rest of bulk edit is unchanged.
* The same rule is now on the issue itself, so it also holds for the edit pages
  of other plugins: the change is not saved and the page shows why. Automatic
  changes, mail replies and subtasks that go along with their parent are
  unchanged.
* Redmine 7 webhooks: an issue event is only delivered to hooks whose owner may
  open the issue (admin, `view_issue_description`, assignee, watcher with
  `view_watched_issues`). The webhook payload carries the description and the
  journal, which the issue page refuses to the other users.
* Attachments follow the issue details permission, also the stored emails of the
  helpdesk plugin; the attachments column of the issue list is empty for an
  issue the user may not open.
* The Last notes column of the issue lists, the notes and file names in the
  changes feed and the last comment on the cards of redmine_agile follow the
  issue details permission.
* Issue lists no longer show the description of issues the user may not open:
  HTML description column, CSV, PDF, Atom and `GET /issues.json` / `.xml`
  (the description reads `null` there). Before, the column was only hidden as a
  whole per project, so a tracker-scoped grant or the API index still exposed
  every description.
* The issue page (show, edit, update) is refused in a `before_action`. A refused
  update no longer runs the `after_action`s of other plugins (helpdesk answered
  500 instead of 403).
* Helpdesk 4.3: the `helpdesk_ticket` API section reads the contact through
  `HelpdeskTicket#contact` (renamed from `#customer`); the section disappeared
  with helpdesk 4.3.x.
* The `helpdesk_ticket` API section follows redmine_issue_field_visibility for
  the description of the ticket.
* The `helpdesk_ticket` API section follows the permission to view private
  notes.
* The author of a private issue opens it with the issues visibility "All non
  private issues" too, as Redmine shows it to them.
* Closed projects: `view_issue_description`, `view_watched_issues` and
  `view_activities` keep working there, as core's view permissions do. Before,
  only assignees and administrators could still open an issue of a closed
  project, and the activity tab was gone for everyone. Changes stay refused.
* No link to a page the plugin refuses: the age of an issue or a note no longer
  links to the project activity without `view_activities`, and a subtask, parent
  or related issue the user may not open is shown without a link, as are
  Previous and Next on the issue page, the number and subject in the issue
  lists, the titles in the search results and the activity, and `#123` and the
  issue macro in a text. In the context menu, Edit, Copy and every change are
  disabled for such an issue; with several issues, Copy, a tracker that would
  open one, and assigning them to the user or a group of theirs. Watch is
  disabled where the plugin refuses it.
* The same in the issue mails (HTML and plain text) and the Atom feeds: the
  number and subject stay, without a link to an issue or to the diff of a
  description the recipient may not open. The id of a feed entry is unchanged,
  so feed readers do not show it again.
* Do not add a watcher who may not open the issue: Redmine's automatic watch of
  the writer of a change or a reply by mail follows the same rule as Watch.
* Add watchers modal: users checked on one page of candidates stay checked on
  another page.
* The projects list with the last activity date no longer answers 500 to a user
  who is not an administrator.
* Rails tests against a real database (`test/`) and browser scenarios
  (`test/e2e/`) next to the RSpec specs.
* Fewer queries on the issue list, activity, My page, calendar, search and
  context menu: Issue#visible? asks the watchers only when Redmine itself does
  not show the issue, and the memberships of the user are loaded once per request.
  In a GET request the watched issues and the rights per project are read once too.
  The queries of such a request name the watched issues, up to 5,000, instead of looking them up again.
* Search decides in the database which descriptions and files count, in the search
  Redmine does anyway: it no longer searches twice or loads every issue and file found.
* Issue lists, search and files also show the watched issues of a public project to
  a watcher who is no member of it, when the role Non member (or the roles the project
  gives to the group of non members) has `view_watched_issues` and `view_issues`: the
  issues whose page this watcher may already open.
* `view_watched_issues` shows watched issues only in the projects where the user has
  `view_issues` too, for members as for Non member. Without it the issue page already
  answered 403; the lists, search, files and issue mails now follow.

### 0.2.2
* Fixed cross-project leak in `Issue.visible_condition`: the watcher clause is
  OR'ed outside the condition returned by core, which is where the caller's
  project restriction lives, so project scoped callers also received watched
  issues from every other project the user is a member of. Most visible on the
  project activity tab (`/projects/<identifier>/activity`), which scopes through
  `visible_condition`'s options instead of through a query statement; issue lists
  were unaffected because `IssueQuery` applies its project filter separately.
* The watcher clause now honours `options[:project]` and, when set,
  `options[:with_subprojects]` (requested project plus its descendants).
  Cross-project and global callers, as well as the `Journal` and `TimeEntry`
  paths, keep their previous SQL unchanged.
* Added regression specs for project scoped, subproject scoped and unscoped
  callers.

### 0.2.1
* Fix SystemStackError: convert IssuesController patch to prepend

### 0.2.0
* Complete refactoring of the plugin.

### 0.1.5
* Fixed issue with `view_issues` permission not showing relations correctly.

### 0.1.4
* Fixed mixed-role authorization leak where `view_issue_description` could be
  combined across roles to expose descriptions outside the role's
  `issues_visibility` scope.
* Restored watcher-based visibility exception so `view_watched_issues` can make
  watched issues visible independent of base issues visibility constraints.
* Added regression and edge-case specs for mixed-role, watcher exception,
  own-only, and private/default visibility behavior.

### 0.1.3
* Added `view_watched_issues` permission to allow watcher-based visibility when
  granted on a role.
* Updated issue visibility logic and added RSpec coverage for watcher,
  assignment, and permission flows.
* Documented watcher usage, testing instructions, and bumped plugin metadata version.

### 0.1.2
* Correction for more consistent access based on user permissions.
* Removed filter on `root_issue`, has been moved to the `redmine_parent_child_filters` plugin.
* Resolved potential issue: `SystemStackError (stack level too deep)`.
  Converted methods to use `alias_method`.
* Update `locales`.
