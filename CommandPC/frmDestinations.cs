using System;
using System.Drawing;
using System.Windows.Forms;
using Command.Lib;
using Command.Services;

namespace Command
{
    /// <summary>Cadastro das pastas de destino nomeadas que o celular pode escolher ao enviar arquivos.</summary>
    public class frmDestinations : Form
    {
        private sealed record IconOption(string Key, string Label)
        {
            public override string ToString() => Label;
        }

        private readonly IDestinationFolderStore _store;
        private readonly ListBox _list = new() { Dock = DockStyle.Fill, IntegralHeight = false };
        private readonly TextBox _name = new() { Dock = DockStyle.Fill, MaxLength = 40 };
        private readonly ComboBox _icon = new() { Dock = DockStyle.Fill, DropDownStyle = ComboBoxStyle.DropDownList };
        private readonly Button _remove;

        public frmDestinations(IDestinationFolderStore store)
        {
            _store = store;
            Text = L.Ui("Command — Pastas de destino");
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            AutoScaleMode = AutoScaleMode.Dpi;
            MinimumSize = new Size(460, 380);
            ClientSize = new Size(480, 380);

            _icon.Items.AddRange(new object[]
            {
                new IconOption("folder", L.Ui("Pasta")),
                new IconOption("tv", L.Ui("TV")),
                new IconOption("movie", L.Ui("Filme")),
                new IconOption("doc", L.Ui("Documento")),
                new IconOption("music", L.Ui("Música")),
                new IconOption("image", L.Ui("Imagem")),
            });
            _icon.SelectedIndex = 0;

            _remove = new Button
            {
                Text = L.Ui("Remover selecionada"),
                AutoSize = true,
                Enabled = false,
                Margin = new Padding(0, 6, 0, 8),
            };
            _remove.Click += (_, _) => RemoveSelected();

            _list.SelectedIndexChanged += (_, _) => UpdateRemoveState();

            var label = new Label
            {
                Text = L.Ui("Nome (vazio = nome da pasta) e ícone:"),
                AutoSize = true,
                Margin = new Padding(0, 4, 0, 4),
            };

            var inputRow = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 2,
                RowCount = 1,
                AutoSize = true,
                Margin = new Padding(0, 0, 0, 8),
            };
            inputRow.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 65F));
            inputRow.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 35F));
            _name.Margin = new Padding(0, 0, 8, 0);
            _icon.Margin = new Padding(0);
            inputRow.Controls.Add(_name, 0, 0);
            inputRow.Controls.Add(_icon, 1, 0);

            var add = new Button
            {
                Text = L.Ui("Escolher pasta e adicionar…"),
                AutoSize = true,
                Margin = new Padding(0),
            };
            add.Click += (_, _) => AddFolder();

            var close = new Button
            {
                Text = L.Ui("Fechar"),
                AutoSize = true,
                Anchor = AnchorStyles.Right,
                Margin = new Padding(8, 0, 0, 0),
            };
            close.Click += (_, _) => Close();
            AcceptButton = close;

            var footerRow = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 2,
                RowCount = 1,
                AutoSize = true,
                Margin = new Padding(0, 4, 0, 0),
            };
            footerRow.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100F));
            footerRow.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            footerRow.Controls.Add(add, 0, 0);
            footerRow.Controls.Add(close, 1, 0);

            var layout = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 1,
                RowCount = 5,
                Padding = new Padding(12),
            };
            layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100F));
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100F));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));

            layout.Controls.Add(_list, 0, 0);
            layout.Controls.Add(_remove, 0, 1);
            layout.Controls.Add(label, 0, 2);
            layout.Controls.Add(inputRow, 0, 3);
            layout.Controls.Add(footerRow, 0, 4);

            Controls.Add(layout);
            Reload();
        }

        private void Reload()
        {
            _list.Items.Clear();
            foreach (var d in _store.List()) _list.Items.Add($"{d.Name}  —  {d.Path}");
            UpdateRemoveState();
        }

        private void UpdateRemoveState()
        {
            _remove.Enabled = _list.SelectedIndex >= 0 && _list.SelectedIndex < _list.Items.Count;
        }

        private void RemoveSelected()
        {
            var items = _store.List();
            if (_list.SelectedIndex < 0 || _list.SelectedIndex >= items.Count) return;

            var selected = items[_list.SelectedIndex];
            var confirm = MessageBox.Show(
                this,
                L.Ui("Remover a pasta de destino \"{name}\"?", ("name", selected.Name)),
                Text,
                MessageBoxButtons.YesNo,
                MessageBoxIcon.Question,
                MessageBoxDefaultButton.Button2);
            if (confirm != DialogResult.Yes) return;

            _store.Remove(selected.Id);
            Reload();
        }

        private void AddFolder()
        {
            using var dialog = new FolderBrowserDialog();
            if (dialog.ShowDialog(this) != DialogResult.OK) return;
            var name = string.IsNullOrWhiteSpace(_name.Text) ? new System.IO.DirectoryInfo(dialog.SelectedPath).Name : _name.Text;
            var iconKey = (_icon.SelectedItem as IconOption)?.Key ?? "folder";
            try
            {
                _store.Add(name, iconKey, dialog.SelectedPath);
                _name.Clear();
                Reload();
            }
            catch (ArgumentException ex)
            {
                MessageBox.Show(this, ex.Message, Text, MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
        }
    }
}
