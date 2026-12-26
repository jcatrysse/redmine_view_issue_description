# frozen_string_literal: true

require_relative '../test_helper'

# Issue mails and Atom feeds have no link to an issue the user may not open: the
# text stays, as on the pages (refused_links_test.rb).
class MailAndFeedLinksTest < Redmine::IntegrationTest
  include RedmineViewIssueDescription::TestHelper

  fixtures :projects, :users, :email_addresses, :user_preferences, :members, :member_roles, :roles,
           :trackers, :projects_trackers, :enabled_modules, :issue_statuses,
           :issues, :enumerations, :watchers, :journals, :journal_details

  setup do
    # See mailer_description_test.rb: the e2e configuration.yml may set :file.
    @delivery_method = ActionMailer::Base.delivery_method
    ActionMailer::Base.delivery_method = :test
    Setting.plain_text_mail = '0'
    @dlopper = User.find_by_login('dlopper') # Developer in ecookbook, no view_issue_description
    vid_grant(Role.find_by_name('Developer'), :view_activities)
    @refused = issue('A & B <x>')
    @opened = issue('opened', assigned_to: @dlopper)
    @journals = [@refused, @opened].index_with { |i| described(i) }
  end

  teardown do
    ActionMailer::Base.delivery_method = @delivery_method
  end

  def issue(name, attributes = {})
    Issue.generate!({ project_id: 1, tracker_id: 1, author_id: 1, subject: "Vidmail #{name}" }.merge(attributes))
  end

  def described(issue)
    issue.init_journal(User.find(1))
    issue.update!(description: "Vidmail text of #{issue.id}")
    issue.journals.last
  end

  # The HTML and the text part of the mails about a new issue and about an update.
  def mails(issue, user = @dlopper)
    [Mailer.issue_add(user, issue), Mailer.issue_edit(user, @journals[issue])].map do |mail|
      sent = mail.deliver_now
      [sent.html_part.body.decoded, sent.text_part.body.decoded]
    end
  end

  test 'the mails have no link to an issue the recipient may not open' do
    mails(@refused).each do |html, text|
      assert_not_includes html, "/issues/#{@refused.id}"
      assert_not_includes html, 'href=""'
      assert_not_includes html, '/diff'
      assert_includes html, "Bug ##{@refused.id}: Vidmail A &amp; B &lt;x&gt;"
      assert_includes html, "##{@refused.id} has been"
      assert_not_includes text, "/issues/#{@refused.id}"
      assert_includes text, "Bug ##{@refused.id}: Vidmail A & B <x>\n"
    end
    assert_includes mails(@refused).last.first, '<li><strong>Description</strong> updated</li>'
  end

  test 'the mails link to an issue the recipient may open' do
    (mails(@opened) + mails(@refused, User.find(1))).each do |html, text|
      assert_match %r{<h1[^>]*>\s*<a [^>]*href="http://[^"]+/issues/\d+[^>]*>Bug #}, html
      assert_match %r{<a [^>]*href="http://[^"]+/issues/\d+[^>]*>#\d+</a> has been}, html
      assert_match %r{^http://\S+/issues/\d+}, text
    end
    assert_match %r{<strong>Description</strong> updated \(<a [^>]*href="http://[^"]+/journals/\d+/diff}, mails(@opened).last.first
  end

  test 'one update mailed to two recipients: each gets their own links' do
    assert_not_includes mails(@refused).last.first, "/issues/#{@refused.id}"
    assert_includes mails(@refused, User.find(1)).last.first, "/issues/#{@refused.id}"
    assert_not_includes mails(@refused).last.first, "/issues/#{@refused.id}"
  end

  # The links of the entries of a feed, per title.
  def entries(path)
    get path
    assert_response :success
    Nokogiri::XML(response.body, &:strict).remove_namespaces!.xpath('//entry').to_h do |entry|
      [entry.at('title').text, entry.xpath('link/@href').map(&:value)]
    end
  end

  test 'the feeds link only to an issue the user may open' do
    log_user('dlopper', 'foo')
    ['/projects/ecookbook/issues.atom?set_filter=1&sort=id:desc', '/projects/ecookbook/activity.atom?show_issues=1',
     '/issues/changes.atom?set_filter=1&project_id=ecookbook'].each do |path|
      links = entries(path)
      refused, opened = [@refused, @opened].map { |i| links.select { |title, _| title.include?(i.subject) } }
      assert refused.any? && opened.any?, path
      assert_empty refused.values.flatten, path
      assert opened.values.all? { |hrefs| hrefs.one? && hrefs.first.include?("/issues/#{@opened.id}") }, path
      assert_not_includes response.body, "/journals/#{@journals[@refused].id}/diff"
      assert_equal 1, Nokogiri::XML(response.body).remove_namespaces!.xpath('/feed/link[@rel="alternate"]').size
    end
    assert_includes response.body, "/journals/#{@journals[@opened].id}/diff"
  end

  test 'the feeds of an administrator keep every link' do
    log_user('admin', 'admin')
    ['/projects/ecookbook/issues.atom?set_filter=1&sort=id:desc', '/projects/ecookbook/activity.atom?show_issues=1',
     '/issues/changes.atom?set_filter=1&project_id=ecookbook'].each do |path|
      assert entries(path).values.all?(&:one?), path
    end
  end
end
