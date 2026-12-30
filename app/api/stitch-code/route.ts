import { stitchCode } from "../analysis";

export function POST(request: Request) {
  return stitchCode(request);
}
