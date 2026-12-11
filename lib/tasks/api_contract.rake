namespace :api_contract do
  desc "Regenerate Daybreak's widget schema and API reference"
  task generate: :environment do
    ApiContract::Publication.new.files.each { |path, content| Rails.root.join(path).binwrite(content) }
  end

  desc "Check generated Daybreak API artifacts for drift"
  task check: :environment do
    stale = ApiContract::Publication.new.files.filter_map do |path, content|
      path unless Rails.root.join(path).binread == content.b
    end
    abort "Regenerate API artifacts with bin/rails api_contract:generate: #{stale.join(', ')}" if stale.any?
  end

  desc "Stamp published API artifacts with the image's producer commit"
  task stamp: :environment do
    ApiContract::Publication.new(producer_commit: AppStatus.producer_commit).files.each do |path, content|
      Rails.root.join(path).binwrite(content)
    end
  end
end
