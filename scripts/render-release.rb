# Render the checked-in resources without writing to the cluster or the source tree.
require "yaml"
tag, phase = ARGV
abort "Expected vMAJOR.MINOR.PATCH" unless /\Av\d+\.\d+\.\d+\z/.match?(tag)
resources = YAML.load_stream(File.read("deploy/kubernetes/flowcydraw.yaml"))
jobs, services = resources.partition { |r| r.fetch("kind") == "Job" }
abort "Expected one migration Job" unless jobs.size == 1
jobs.first["metadata"]["name"] = "flowcydraw-migrate-#{tag.tr('.', '-')}"
jobs.first["spec"]["ttlSecondsAfterFinished"] = 86400
images = []
resources.each do |resource|
  next unless %w[Job Deployment].include?(resource["kind"])
  resource.dig("spec", "template", "spec", "containers").each do |container|
    image = container.fetch("image").split(":").first
    abort "Unexpected image #{image}" unless %r{\Aghcr\.io/rxtech-lab/flowcydraw-(?:web|api)\z}.match?(image)
    images << image
    container["image"] = "#{image}:#{tag}"
  end
end
case phase
when "images" then puts images.uniq
when "migration" then puts YAML.dump_stream(*jobs)
when "services" then puts YAML.dump_stream(*services)
when "deployments" then puts services.select { |r| r["kind"] == "Deployment" }.map { |r| r["metadata"]["name"] }
else abort "Unknown phase"
end
