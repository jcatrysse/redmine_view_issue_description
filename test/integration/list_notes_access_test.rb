# frozen_string_literal: true

require_relative '../test_helper'

# The Last notes column of the issue list and the changes feed show the notes
# (and the feed the file names) only of issues the user may open.
class ListNotesAccessTest < Redmine::IntegrationTest
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers, :journals, :journal_details

  setup do
    @dlopper = User.find_by_login('dlopper') # Developer in ecookbook, no view_issue_description
    @role = Role.find_by_name('Developer')
    @hidden = issue_with_note('hidden')
    @assigned = issue_with_note('assigned', assigned_to: @dlopper)
    log_user('dlopper', 'foo')
  end

  def issue_with_note(name, attributes = {})
    issue = Issue.generate!({ project_id: 1, tracker_id: 1, author_id: 1, subject: "Vidlist #{name}" }.merge(attributes))
    journal = Journal.create!(journalized: issue, user: User.find(1), notes: "Vidlist #{name} note")
    journal.details.create!(property: 'attachment', prop_key: '1', value: "vidlist-#{name}.pdf")
    issue
  end

  def list(format = nil)
    get "/projects/ecookbook/issues#{format}", params: { set_filter: 1, c: %w[subject last_notes] }
    assert_response :success
    response.body
  end

  def feed
    get '/issues/changes.atom', params: { project_id: 'ecookbook', set_filter: 1 }
    assert_response :success
    response.body
  end

  def count_queries(work)
    queries = 0
    counter = ->(*, payload) { queries += 1 unless payload[:name] == 'SCHEMA' || payload[:cached] }
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &work)
    queries
  end

  test 'issue list: the issue stays, its last notes do not' do
    list
    assert_select "tr#issue-#{@hidden.id}"
    assert_not_includes response.body, 'Vidlist hidden note'
    assert_select 'td.last_notes', text: /Vidlist assigned note/
  end

  test 'issue list CSV: no last notes of an issue the user may not open' do
    assert_includes list('.csv'), 'Vidlist hidden'
    assert_not_includes response.body, 'Vidlist hidden note'
    assert_includes response.body, 'Vidlist assigned note'
  end

  test 'issue list PDF: no last notes of an issue the user may not open' do
    texts = []
    Redmine::Export::PDF::ITCPDF.any_instance.stubs(:RDMwriteFormattedCell).with { |*args| texts << args[4].to_s }
    list('.pdf')

    assert_not_includes texts.join, 'Vidlist hidden note'
    assert_includes texts.join, 'Vidlist assigned note'
  end

  test 'issue list: view_issue_description gives the last notes' do
    vid_grant(@role, :view_issue_description)

    assert_includes list, 'Vidlist hidden note'
    assert_includes list('.csv'), 'Vidlist hidden note'
  end

  test 'issue list: a grant for another tracker gives no last notes' do
    vid_grant(@role, :view_issue_description)
    @role.set_permission_trackers(:view_issue_description, [2])
    @role.save!

    assert_not_includes list, 'Vidlist hidden note'
    assert_includes response.body, 'Vidlist assigned note'
  end

  test 'issue list: a watcher gets the last notes with view_watched_issues' do
    Watcher.create!(watchable: @hidden, user: @dlopper)
    assert_not_includes list, 'Vidlist hidden note'

    vid_grant(@role, :view_watched_issues)
    assert_includes list, 'Vidlist hidden note'
  end

  test 'last notes read without the preload follow the same rule' do
    User.current = @dlopper
    assert_nil Issue.find(@hidden.id).last_notes
    assert_equal 'Vidlist assigned note', Issue.find(@assigned.id).last_notes

    User.current = User.find(1)
    assert_equal 'Vidlist hidden note', Issue.find(@hidden.id).last_notes
  end

  test 'changes feed: the update stays, its notes and file names do not' do
    assert_includes feed, 'Vidlist hidden'
    assert_not_includes response.body, 'Vidlist hidden note'
    assert_not_includes response.body, 'vidlist-hidden.pdf'
    assert_includes response.body, 'Vidlist assigned note'
    assert_includes response.body, 'vidlist-assigned.pdf'
  end

  test 'changes feed: view_issue_description gives the notes and file names' do
    vid_grant(@role, :view_issue_description)

    assert_includes feed, 'Vidlist hidden note'
    assert_includes response.body, 'vidlist-hidden.pdf'
  end

  test 'changes feed: admin reads everything' do
    reset!
    log_user('admin', 'admin')

    assert_includes feed, 'Vidlist hidden note'
    assert_includes response.body, 'vidlist-hidden.pdf'
  end

  test 'the feed of one issue is refused without detail access' do
    get "/issues/#{@hidden.id}.atom"
    assert_response :forbidden
  end

  test 'the check costs no query per issue' do
    vid_grant(@role, :view_watched_issues) # the check looks at assignee and watchers too
    User.current = @dlopper
    query = -> { IssueQuery.new(name: '_', project: Project.find(1), column_names: %w[subject last_notes]) }
    both = lambda do
      [count_queries(-> { query.call.issues.each(&:last_notes) }), count_queries(-> { query.call.journals.each(&:notes) })]
    end
    warm = lambda do
      both.call # fills the caches that a new issue cleared
      both.call
    end
    issue_with_note('of another user', assigned_to: User.find(2))
    before = warm.call
    8.times { |n| issue_with_note("more #{n}", assigned_to: n.even? ? User.find(2) : nil) }

    assert_equal before, warm.call
    notes = query.call.issues.map(&:last_notes) + query.call.journals.map(&:notes)
    assert_equal 2, notes.count('Vidlist assigned note')
    assert_not_includes notes, 'Vidlist hidden note'
  end
end
