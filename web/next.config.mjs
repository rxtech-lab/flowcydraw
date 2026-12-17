export default {
  output: process.env.BUILD_STANDALONE === "1" ? "standalone" : undefined,
  devIndicators: false,
  async rewrites() {
    return ["api", "ws"].map((path) => ({
      source: "/" + path + "/:path*",
      destination:
        (process.env.API_URL || "http://localhost:8080") +
        "/" +
        path +
        "/:path*",
    }));
  },
};
