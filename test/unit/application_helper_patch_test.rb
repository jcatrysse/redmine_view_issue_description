# frozen_string_literal: true

require_relative '../test_helper'

# Links to issues and to the activity follow what the user may open.
class VidApplicationHelperPatchTest < Redmine::HelperTest
  include RedmineViewIssueDescription::TestHelper
  include ERB::Util

  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles, :groups_users,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers

  setup do
    @dlopper = User.find_by_login('dlopper')
    @role = Role.find_by_name('Developer')
    @group = Group.generate!
    @group.users << @dlopper
    User.current = User.find(@dlopper.id)
  end

  def issue(attributes = {})
    Issue.generate!({ project_id: 1, tracker_id: 1, author_id: 1, subject: 'Vidhelper' }.merge(attributes))
  end

  def linked?(issue)
    link_to_issue(Issue.find(issue.id)).include?('<a ')
  end

  test 'an issue has a link exactly when its page opens' do
    with_settings issue_group_assignment: '1' do
      Member.create!(project_id: 1, principal: @group, roles: [@role])
      issues = [issue, issue(assigned_to: @dlopper), issue(assigned_to: @group), issue, issue]
      Watcher.create!(watchable: issues[3], user: @dlopper)
      Watcher.create!(watchable: issues[4], user: @group)
      User.current = User.find(@dlopper.id)

      assert_equal [false, true, true, false, false], issues.map { |i| linked?(i) }
      vid_grant(@role, :view_watched_issues)
      @vid_watched_issue_ids = nil
      User.current = User.find(@dlopper.id)
      assert_equal [false, true, true, true, true], issues.map { |i| linked?(i) }
      issues.each { |i| assert_equal Issue.find(i.id).detail_access_granted?(User.current), linked?(i) }

      vid_grant(@role, :view_issue_description)
      User.current = User.find(@dlopper.id)
      assert issues.all? { |i| linked?(i) }
    end
  end

  test 'without a link the subject stays escaped' do
    assert_equal 'Bug #7: a &lt;script&gt; &amp; b',
                 link_to_issue(issue(subject: 'a <script> & b')).sub(/#\d+/, '#7')
  end

  test 'an issue named in many texts is looked up once' do
    named = issue
    User.current = User.find(@dlopper.id)
    loads = 0
    counter = ->(*, payload) { loads += 1 if payload[:sql].match?(/SELECT .issues.\.\* FROM/) && !payload[:cached] }
    texts = ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') do
      Array.new(3) { textilizable("see ##{named.id}") }
    end
    assert_equal ["<p>see ##{named.id}</p>"], texts.uniq
    assert_equal 4, loads # one per text by core, one for the three texts here
  end

  test 'a list of links costs no query per issue' do
    vid_grant(@role, :view_watched_issues)
    ids = Array.new(6) { issue.id }
    User.current = User.find(@dlopper.id)
    queries = lambda do |list|
      loaded = Issue.where(id: list).preload(:tracker, :status, :priority, project: :enabled_modules).to_a
      @vid_watched_issue_ids = nil
      count = 0
      counter = ->(*, payload) { count += 1 unless payload[:name] == 'SCHEMA' || payload[:cached] }
      ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { loaded.each { |i| link_to_issue(i) } }
      count
    end
    queries.call(ids.first(1)) # fills what core keeps per user
    assert_equal queries.call(ids.first(2)), queries.call(ids)
    assert ids.none? { |id| linked?(Issue.find(id)) }
  end
end
