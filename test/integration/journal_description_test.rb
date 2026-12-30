# frozen_string_literal: true

require_relative '../test_helper'

# More ways to what the page of an issue shows (decision q3 of 2026-10-07): the
# diff of a change in the history (/journals/:id/diff), quoting the issue or one
# of its notes in a reply (POST /issues/:id/quoted) and editing a note
# (/journals/:id/edit). All are refused to a user who may not open the issue.
class JournalDescriptionTest < Redmine::IntegrationTest
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers, :journals, :journal_details

  setup do
    @project = Project.find('ecookbook')
    @dlopper = User.find_by_login('dlopper') # Developer in ecookbook, no view_issue_description
    @role = Role.find_by_name('Developer')
    @issue = Issue.generate!(project: @project, tracker: Tracker.find(1), author: User.find(1),
                             description: 'Vidjournal old description')
    @issue.init_journal(User.find(1), 'Vidjournal note')
    @issue.update!(description: 'Vidjournal new description')
    @journal = @issue.journals.last
    @detail = @journal.details.detect { |d| d.prop_key == 'description' }
    log_user('dlopper', 'foo')
  end

  def quote_note(issue)
    post "/issues/#{issue.id}/quoted", params: { journal_id: @journal.id }, xhr: true
  end

  test 'the description diff is refused to a user who may not open the issue' do
    get "/journals/#{@journal.id}/diff"
    assert_response :forbidden
    assert_not_includes response.body, 'Vidjournal'

    get "/journals/#{@journal.id}/diff", params: { detail_id: @detail.id }
    assert_response :forbidden
  end

  test 'the assignee gets the description diff' do
    @issue.update_column(:assigned_to_id, @dlopper.id)

    get "/journals/#{@journal.id}/diff", params: { detail_id: @detail.id }
    assert_response :success
    assert_select 'span.diff_in', text: 'new'
  end

  test 'view_issue_description gives the description diff' do
    vid_grant(@role, :view_issue_description)

    get "/journals/#{@journal.id}/diff"
    assert_response :success
    assert_select 'span.diff_out', text: 'old'
  end

  test 'quoting the issue (its description) is refused to a user who may not open it' do
    post "/issues/#{@issue.id}/quoted", xhr: true
    assert_response :forbidden
    assert_not_includes response.body, 'Vidjournal'
  end

  test 'quoting a note is refused to a user who may not open the issue' do
    quote_note(@issue)
    assert_response :forbidden
    assert_not_includes response.body, 'Vidjournal'
  end

  test 'quoting a note through another issue is refused as well' do
    opened = Issue.generate!(project: @project, tracker: Tracker.find(1), author: User.find(1), assigned_to: @dlopper)

    quote_note(opened)
    assert_response :forbidden
    assert_not_includes response.body, 'Vidjournal'
  end

  test 'who may open the issue quotes its notes, a private one only with view_private_notes' do
    @issue.update_column(:assigned_to_id, @dlopper.id)
    quote_note(@issue)
    assert_response :success
    assert_includes response.body, 'Vidjournal note'

    @role.remove_permission!(:view_private_notes)
    @journal.update_column(:private_notes, true)
    quote_note(@issue)
    assert_response :not_found
  end

  test 'the diff of another field is refused to a user who may not open the issue' do
    field = IssueCustomField.generate!(field_format: 'text', is_for_all: true, tracker_ids: [1])
    detail = @journal.details.create!(property: 'cf', prop_key: field.id.to_s, old_value: 'Vidjournal cf old', value: 'Vidjournal cf new')
    get "/journals/#{@journal.id}/diff", params: { detail_id: detail.id }
    assert_response :forbidden
    assert_not_includes response.body, 'Vidjournal'

    vid_grant(@role, :view_issue_description)
    get "/journals/#{@journal.id}/diff", params: { detail_id: detail.id }
    assert_response :success
    assert_select 'span.diff_out', text: 'old'
  end

  test 'editing a note is refused to a user who may not open the issue' do
    @role.add_permission!(:edit_issue_notes)
    get "/journals/#{@journal.id}/edit", xhr: true
    assert_response :forbidden
    assert_not_includes response.body, 'Vidjournal'
    put "/journals/#{@journal.id}", params: { journal: { notes: 'Changed' } }, xhr: true
    assert_response :forbidden
    assert_equal 'Vidjournal note', @journal.reload.notes

    vid_grant(@role, :view_issue_description)
    get "/journals/#{@journal.id}/edit", xhr: true
    assert_response :success
    assert_includes response.body, 'Vidjournal note'
    put "/journals/#{@journal.id}", params: { journal: { notes: 'Changed' } }, xhr: true
    assert_response :success
    assert_equal 'Changed', @journal.reload.notes
  end

  test 'quoting the issue works with view_issue_description' do
    vid_grant(@role, :view_issue_description)

    post "/issues/#{@issue.id}/quoted", xhr: true
    assert_response :success
    assert_includes response.body, 'Vidjournal new description'
  end
end
