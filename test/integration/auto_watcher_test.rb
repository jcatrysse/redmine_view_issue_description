# frozen_string_literal: true

require_relative '../test_helper'

# Redmine adds the writer of a change as a watcher. Here that is left out when the
# writer may not open the issue, wherever the change comes from.
class AutoWatcherTest < Redmine::IntegrationTest
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers, :journals, :journal_details, :workflows

  setup do
    @dlopper = User.find_by_login('dlopper') # Developer in ecookbook, no view_issue_description
    @role = Role.find_by_name('Developer')
    vid_grant(@role, :view_issues, :view_watched_issues, :edit_issues, :add_issues, :add_issue_notes,
              :add_issue_watchers, :manage_issue_relations)
    vid_grant(Role.find_by_name('Manager'), :view_watched_issues) # jsmith
    # what a user has by default, and the automatic watch of the assignee
    [2, 3].each { |id| User.find(id).pref.update!(auto_watch_on: %w[issue_created issue_contributed_to issue_assigned_to_me]) }
    @closed = issue
    @own = issue(assigned_to: @dlopper)
    log_user('dlopper', 'foo')
  end

  def issue(attributes = {})
    Issue.generate!({ project_id: 1, tracker_id: 1, author_id: 1, subject: 'Vidwatch' }.merge(attributes))
  end

  def assert_stays_closed(issue = @closed)
    assert_not Issue.find(issue.id).watched_by?(@dlopper)
    get "/issues/#{issue.id}"
    assert_response :forbidden
  end

  def reply(issue, headers = {})
    headers = { 'From' => 'dlopper@somenet.foo', 'To' => 'redmine@somenet.foo', 'Subject' => "Re: [##{issue.id}]" }.merge(headers)
    email = "#{headers.map { |name, value| "#{name}: #{value}" }.join("\n")}\nContent-Type: text/plain\n\nVidwatch reply\n"
    with_settings mail_handler_api_enabled: '1', mail_handler_api_key: 'secret' do
      post '/mail_handler', params: { key: 'secret', email: email }
    end
    assert_response :created
    assert_equal ['Vidwatch reply', @dlopper], issue.journals.last.then { |journal| [journal.notes.strip, journal.user] }
  end

  test 'a bulk edit' do
    [{ notes: 'Vidwatch note' }, { issue: { priority_id: 7 } }].each do |change|
      patch '/issues/bulk_update', params: { ids: [@own.id, @closed.id] }.merge(change)
      assert_response :redirect
      assert_equal @dlopper, @closed.journals.last.user
      assert_stays_closed
    end
    assert_equal ['Vidwatch note', nil], @closed.journals.order(:id).map { |journal| journal.notes.presence }
    assert @own.reload.watched_by?(@dlopper)
  end

  test 'a relation from another issue' do
    with_settings cross_project_issue_relations: '0' do
      post "/issues/#{@own.id}/relations", params: { relation: { issue_to_id: @closed.id, relation_type: 'relates' } }
    end
    assert_equal @dlopper, @closed.journals.last.user
    assert_stays_closed
  end

  test 'a reply by mail' do
    reply(@closed)
    assert_stays_closed
    reply(@closed, 'Cc' => 'dlopper@somenet.foo, jsmith@somenet.foo')
    assert_stays_closed
    assert_includes @closed.reload.watcher_user_ids, 2
    reply(@own, 'Cc' => 'dlopper@somenet.foo')
    assert @own.reload.watched_by?(@dlopper)
  end

  test 'who assigns an issue of theirs to somebody else keeps following it' do
    Watcher.where(watchable: @own).delete_all
    put "/issues/#{@own.id}", params: { issue: { assigned_to_id: 2 } }
    assert_redirected_to "/issues/#{@own.id}"
    follow_redirect!
    assert_response :success
    assert @own.reload.watched_by?(@dlopper)
  end

  test 'the author of a new issue and who gets one assigned watch it' do
    post '/projects/ecookbook/issues', params: { issue: { tracker_id: 1, subject: 'Vidwatch new', priority_id: 5, assigned_to_id: 2 } }
    created = Issue.find_by!(subject: 'Vidwatch new')
    assert_equal [2, 3], created.watcher_user_ids.sort
    follow_redirect!
    assert_response :success
  end

  if Redmine::Plugin.installed?(:redmine_context_menu_actions)
    test 'a note from the context menu' do
      post '/context_menu_actions/notes', params: { ids: [@closed.id], notes: 'Vidwatch note' }, xhr: true
      assert_response :success
      assert_equal 'Vidwatch note', @closed.journals.last.notes
      assert_stays_closed
    end
  end

  if defined?(HelpdeskTicket)
    test 'a reply to the mailbox of the helpdesk' do
      [:contacts, :contacts_helpdesk].each { |name| @closed.project.enable_module!(name) }
      ContactsSetting['helpdesk_add_email_watchers', 1] = 1
      email = "From: dlopper@somenet.foo\nTo: helpdesk@example.net\nCc: jsmith@somenet.foo\nMessage-ID: <vidwatch@example.net>\n" \
              "Subject: Re: Question [##{@closed.id}]\nContent-Type: text/plain\n\nVidwatch reply\n"
      User.current = nil
      HelpdeskMailer.receive(email, issue: { project_id: 'ecookbook' })
      assert_equal [@dlopper, 'Vidwatch reply'], @closed.journals.last.then { |journal| [journal.user, journal.notes.strip] }
      assert_equal [2], @closed.reload.watcher_user_ids
      assert_stays_closed
    end
  end
end
