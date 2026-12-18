export default {
  output: process.env.BUILD_STANDALONE === "1" ? "standalone" : undefined,
  headers() {
    return [
      {
        source: "/.well-known/apple-app-site-association",
        headers: [{ key: "Content-Type", value: "application/json" }],
      },
    ];
  },
  devIndicators: false,
  experimental: { goRoutes: true },
};
