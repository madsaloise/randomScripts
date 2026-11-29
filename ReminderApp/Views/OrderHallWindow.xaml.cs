using System;
using System.Linq;
using System.Windows;
using System.Windows.Threading;
using ReminderApp.Models;
using ReminderApp.Services;

namespace ReminderApp.Views
{
    public partial class OrderHallWindow : Window
    {
        private readonly OrderHallSync _sync;
        private readonly DispatcherTimer _tick;

        public OrderHallWindow(OrderHallSync sync)
        {
            InitializeComponent();
            _sync = sync;
            _sync.Updated += Render;

            _tick = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
            _tick.Tick += (_, _) =>
            {
                foreach (CharacterViewModel c in LstCharacters.Items) c.Tick(DateTime.Now);
            };
            _tick.Start();

            Closed += (_, _) => { _tick.Stop(); _sync.Updated -= Render; };
            Render();
        }

        private void Render()
        {
            TxtPath.Text = string.IsNullOrEmpty(_sync.FilePath) ? "Ingen fil valgt" : _sync.FilePath;

            var selected = LstCharacters.SelectedItem as CharacterViewModel;
            var characters = (_sync.Latest?.Characters?.Values ?? Enumerable.Empty<CharacterData>())
                .Select(c => new CharacterViewModel(c))
                .OrderByDescending(c => c.UpdatedAt)
                .ToList();
            LstCharacters.ItemsSource = characters;
            LstCharacters.SelectedItem = characters.FirstOrDefault(c => c.Realm == selected?.Realm && c.Name == selected?.Name)
                                         ?? characters.FirstOrDefault();
            ShowSelected();

            TxtStatus.Text = _sync.LastError != null
                ? "Fejl: " + _sync.LastError
                : _sync.Latest == null
                    ? ""
                    : $"Indlæst {DateTime.Now:HH:mm:ss}. WoW skriver først filen ved /reload eller logout.";
        }

        private void ShowSelected()
        {
            var c = LstCharacters.SelectedItem as CharacterViewModel;
            CharacterPanel.DataContext = c;
            CharacterPanel.Visibility = c == null ? Visibility.Collapsed : Visibility.Visible;
            TxtNoData.Visibility = c == null ? Visibility.Visible : Visibility.Collapsed;
            TxtNoWorkOrders.Visibility = c is { WorkOrders.Count: 0 } ? Visibility.Visible : Visibility.Collapsed;
            TxtNoMissions.Visibility = c is { Missions.Count: 0 } ? Visibility.Visible : Visibility.Collapsed;
        }

        private void LstCharacters_SelectionChanged(object sender, System.Windows.Controls.SelectionChangedEventArgs e)
            => ShowSelected();

        private void BtnReload_Click(object sender, RoutedEventArgs e) => _sync.Reload();

        private void BtnPickFolder_Click(object sender, RoutedEventArgs e)
        {
            var dlg = new Microsoft.Win32.OpenFolderDialog { Title = "Vælg din WoW-mappe (den med Wow.exe og WTF)" };
            if (dlg.ShowDialog(this) != true) return;

            var path = OrderHallSync.FindInWowFolder(dlg.FolderName);
            if (path == null)
            {
                MessageBox.Show("Fandt ingen WTF\\Account\\*\\SavedVariables\\OrderHallExport.lua i den mappe.\n\n" +
                                "Log ind i spillet med addon'et slået til og skriv /reload eller log ud først.",
                                "Order Hall", MessageBoxButton.OK, MessageBoxImage.Information);
                return;
            }
            _sync.SetPath(path);
        }

        private void BtnPickFile_Click(object sender, RoutedEventArgs e)
        {
            var dlg = new Microsoft.Win32.OpenFileDialog
            {
                Title = "Vælg OrderHallExport.lua",
                Filter = "OrderHallExport.lua|OrderHallExport.lua|Lua-filer (*.lua)|*.lua",
            };
            if (dlg.ShowDialog(this) == true) _sync.SetPath(dlg.FileName);
        }
    }
}
