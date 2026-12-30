# frozen_string_literal: true

require_relative '../test_helper'

# view_watched_issues counts where the member has view_issues too, as the issue page asks
# it: what the page refuses is in no list, search result, file or mail.
class WatchedIssuesNeedViewIssuesTest < Redmine::IntegrationTest
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers, :attachments, :workflows

  setup do
    set_tmp_attachments_directory
    @member = User.generate!(password: 'watching', password_confirmation: 'watching')
    @project = Project.generate!(enabled_module_names: %w[issue_tracking calendar], is_public: false, trackers: Tracker.all.to_a)
    # Permission to see lists at all, in a project without these issues
    join(Project.generate!(is_public: false), :view_issues, :view_calendar)
    @watched, @other = Array.new(2) { create_issue(1) }
    Watcher.insert!({ watchable_type: 'Issue', watchable_id: @watched.id, user_id: @member.id })
  end

  def join(project, *permissions, visibility: 'own')
    Member.create!(principal: @member, project: project, roles: [Role.generate!(permissions: permissions, issues_visibility: visibility)])
  end

  def create_issue(author_id)
    issue = Issue.generate!(project: @project, author_id: author_id, tracker_id: 1, subject: "Zeppelin #{SecureRandom.hex(4)}",
                            start_date: User.current.today, due_date: User.current.today)
    Attachment.create!(container: issue, file: mock_file(filename: "zeppelin-#{issue.id}.txt"), author_id: 1)
    issue
  end

  # By the end of the subject: a list also shows an issue the user may not open, without a link
  def listed(path, issues)
    get path
    assert_response :success
    issues.select { |issue| response.body.include?(issue.subject.split.last) }
  end

  def assert_lists(expected, issues)
    ['/issues?set_filter=1', '/issues/calendar?set_filter=1', '/search?q=zeppelin&scope=all&issues=1',
     '/search?q=zeppelin&scope=all&issues=1&attachments=only'].each do |path|
      assert_equal expected, listed(path, issues), path
    end
    issues.each do |issue|
      get "/issues/#{issue.id}"
      assert_response(expected.include?(issue) ? :success : :forbidden)
      get "/attachments/#{issue.attachments.first.id}"
      assert_response(expected.include?(issue) ? :success : :forbidden)
    end
  end

  test 'a member without view_issues finds the watched issue nowhere and gets no mail about it' do
    join(@project, :view_watched_issues, visibility: 'all')
    log_user(@member.login, 'watching')

    assert_lists [], [@watched, @other]
    assert_not_includes Issue.find(@watched.id).notified_watchers, @member
  end

  test 'a role with only its own issues and view_watched_issues shows and opens the own and the watched ones' do
    join(@project, :view_issues, :view_issue_description, :view_watched_issues, :view_calendar)
    own = create_issue(@member.id)
    log_user(@member.login, 'watching')

    assert_lists [@watched, own], [@watched, @other, own]
    assert_includes Issue.find(@watched.id).notified_watchers, @member
  end

  test 'view_issues from another role of the member in the project counts' do
    Member.create!(principal: @member, project: @project, roles: [
                     Role.generate!(permissions: [:view_issues], issues_visibility: 'own'),
                     Role.generate!(permissions: [:view_watched_issues])
                   ])
    log_user(@member.login, 'watching')

    assert_lists [@watched], [@watched, @other]
  end
end
