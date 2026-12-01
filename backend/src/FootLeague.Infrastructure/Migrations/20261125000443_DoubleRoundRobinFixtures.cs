using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace FootLeague.Infrastructure.Migrations
{
    /// <inheritdoc />
    public partial class DoubleRoundRobinFixtures : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "fixture_schedules",
                columns: table => new
                {
                    competition_id = table.Column<Guid>(type: "uuid", nullable: false),
                    created_by = table.Column<Guid>(type: "uuid", nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    team_count = table.Column<int>(type: "integer", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_fixture_schedules", x => x.competition_id);
                    table.CheckConstraint("valid_schedule_team_count", "team_count >= 2");
                    table.ForeignKey(
                        name: "FK_fixture_schedules_competitions_competition_id",
                        column: x => x.competition_id,
                        principalTable: "competitions",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "FK_fixture_schedules_users_created_by",
                        column: x => x.created_by,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "fixture_rounds",
                columns: table => new
                {
                    competition_id = table.Column<Guid>(type: "uuid", nullable: false),
                    number = table.Column<int>(type: "integer", nullable: false),
                    leg = table.Column<int>(type: "integer", nullable: false),
                    bye_team_id = table.Column<Guid>(type: "uuid", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_fixture_rounds", x => new { x.competition_id, x.number });
                    table.CheckConstraint("valid_fixture_round", "number > 0 AND leg IN (1,2)");
                    table.ForeignKey(
                        name: "FK_fixture_rounds_competition_teams_bye_team_id_competition_id",
                        columns: x => new { x.bye_team_id, x.competition_id },
                        principalTable: "competition_teams",
                        principalColumns: new[] { "id", "competition_id" },
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_fixture_rounds_fixture_schedules_competition_id",
                        column: x => x.competition_id,
                        principalTable: "fixture_schedules",
                        principalColumn: "competition_id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "fixtures",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    competition_id = table.Column<Guid>(type: "uuid", nullable: false),
                    round_number = table.Column<int>(type: "integer", nullable: false),
                    home_team_id = table.Column<Guid>(type: "uuid", nullable: false),
                    away_team_id = table.Column<Guid>(type: "uuid", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_fixtures", x => x.id);
                    table.CheckConstraint("different_fixture_teams", "home_team_id <> away_team_id");
                    table.ForeignKey(
                        name: "FK_fixtures_competition_teams_away_team_id_competition_id",
                        columns: x => new { x.away_team_id, x.competition_id },
                        principalTable: "competition_teams",
                        principalColumns: new[] { "id", "competition_id" },
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_fixtures_competition_teams_home_team_id_competition_id",
                        columns: x => new { x.home_team_id, x.competition_id },
                        principalTable: "competition_teams",
                        principalColumns: new[] { "id", "competition_id" },
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_fixtures_fixture_rounds_competition_id_round_number",
                        columns: x => new { x.competition_id, x.round_number },
                        principalTable: "fixture_rounds",
                        principalColumns: new[] { "competition_id", "number" },
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "IX_fixture_rounds_bye_team_id_competition_id",
                table: "fixture_rounds",
                columns: new[] { "bye_team_id", "competition_id" });

            migrationBuilder.CreateIndex(
                name: "IX_fixture_schedules_created_by",
                table: "fixture_schedules",
                column: "created_by");

            migrationBuilder.CreateIndex(
                name: "IX_fixtures_away_team_id_competition_id",
                table: "fixtures",
                columns: new[] { "away_team_id", "competition_id" });

            migrationBuilder.CreateIndex(
                name: "IX_fixtures_competition_id_home_team_id_away_team_id",
                table: "fixtures",
                columns: new[] { "competition_id", "home_team_id", "away_team_id" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_fixtures_competition_id_round_number",
                table: "fixtures",
                columns: new[] { "competition_id", "round_number" });

            migrationBuilder.CreateIndex(
                name: "IX_fixtures_home_team_id_competition_id",
                table: "fixtures",
                columns: new[] { "home_team_id", "competition_id" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "fixtures");

            migrationBuilder.DropTable(
                name: "fixture_rounds");

            migrationBuilder.DropTable(
                name: "fixture_schedules");
        }
    }
}
