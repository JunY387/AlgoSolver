import { analyzePhoto } from "../analysis";

export function POST(request: Request) {
  return analyzePhoto(request, "detect");
}
