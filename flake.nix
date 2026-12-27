{
  description = "Synth for macOS";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/ffb3c9b700e759be2ef13237c9d8f953b32a1e46";
    zig = {
      url = "github:mitchellh/zig-overlay/ab9e26090f49f81f3ed4737b817999011ea176a4";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { nixpkgs, zig, ... }:
    let
      system = "aarch64-darwin";
      pkgs = nixpkgs.legacyPackages.${system};
      shell = pkgs.mkShellNoCC {
        packages = [
          zig.packages.${system}."0.17.1"
          pkgs.swiftlint
          pkgs.xcodegen
        ];
      };
    in
    {
      devShells.${system} = {
        default = shell;
        desktop = shell;
      };
    };
}
